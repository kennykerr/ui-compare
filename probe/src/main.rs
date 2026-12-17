//! Watches a benchmark window through Desktop Duplication, the same way for every library: when its
//! final content reaches the screen, how long input takes to change its pixels, and a screenshot.
//!
//! Commands arrive on stdin, one per line:
//!
//! | Command | Effect |
//! |---|---|
//! | `launch <pid> <launch_qpc>` | Find the process's window and record every composed change |
//! | `latency key\|wheel <count>` | Inject input, time each change, then print `done` |
//! | `stop` | Write `<prefix>.probe.json` and `<prefix>.png`, then exit |
//!
//! Times are DWM present times (`DXGI_OUTDUPL_FRAME_INFO::LastPresentTime`), not physical display.

use serde_json::{Value, json};
use std::{
    io::{BufRead, Write},
    sync::mpsc,
    time::Duration,
};
use windows::{
    Win32::{
        Foundation::*,
        Graphics::{
            Direct3D::*,
            Direct3D11::*,
            Dwm::*,
            Dxgi::{Common::*, *},
            Gdi::*,
        },
        System::Performance::*,
        UI::{HiDpi::*, Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
    },
    core::*,
};

/// Box filter size per axis for comparisons.
const SCALE: u32 = 4;
/// Luminance difference that counts as a changed pixel.
const LEVEL: u8 = 24;
/// Fraction of changed pixels allowed when matching the final frame (caret blink, fades).
const SETTLED: f64 = 0.001;
/// Changed filtered pixels that count as a response to input; a caret toggle is about 8.
const SIGNIFICANT: usize = 24;
/// Settled time after which content capture stops.
const STOP_MS: f64 = 2000.0;

struct Output {
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    duplication: IDXGIOutputDuplication,
    monitor: HMONITOR,
    origin: POINT,
    size: (i32, i32),
}

#[derive(Clone)]
struct Frame {
    qpc: i64,
    width: u32,
    height: u32,
    lum: Vec<u8>,
}

struct Capture {
    output: Output,
    hwnd: HWND,
    staging: Option<(ID3D11Texture2D, u32, u32)>,
    pixels: Vec<u8>,
    width: u32,
    height: u32,
    /// Acquire outcomes: timeouts, pointer-only updates, images.
    stats: [usize; 3],
}

fn now() -> i64 {
    let mut value = 0;
    unsafe { QueryPerformanceCounter(&mut value).unwrap() };
    value
}

fn frequency() -> i64 {
    let mut value = 0;
    unsafe { QueryPerformanceFrequency(&mut value).unwrap() };
    value
}

fn outputs() -> Result<Vec<Output>> {
    let mut result = Vec::new();
    unsafe {
        let factory: IDXGIFactory1 = CreateDXGIFactory1()?;
        let mut index = 0;
        while let Ok(adapter) = factory.EnumAdapters1(index) {
            index += 1;
            let mut device = None;
            let mut context = None;
            if D3D11CreateDevice(
                &adapter,
                D3D_DRIVER_TYPE_UNKNOWN,
                HMODULE::default(),
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                None,
                D3D11_SDK_VERSION,
                Some(&mut device),
                None,
                Some(&mut context),
            )
            .is_err()
            {
                continue;
            }
            let (device, context) = (device.unwrap(), context.unwrap());
            let mut slot = 0;
            while let Ok(output) = adapter.EnumOutputs(slot) {
                slot += 1;
                let desc = output.GetDesc()?;
                if !desc.AttachedToDesktop.as_bool() {
                    continue;
                }
                let output: IDXGIOutput5 = output.cast()?;
                let duplication =
                    output.DuplicateOutput1(&device, 0, &[DXGI_FORMAT_B8G8R8A8_UNORM])?;
                let rect = desc.DesktopCoordinates;
                result.push(Output {
                    device: device.clone(),
                    context: context.clone(),
                    duplication,
                    monitor: desc.Monitor,
                    origin: POINT {
                        x: rect.left,
                        y: rect.top,
                    },
                    size: (rect.right - rect.left, rect.bottom - rect.top),
                });
            }
        }
    }
    Ok(result)
}

fn cloaked(hwnd: HWND) -> bool {
    let mut value = 0u32;
    unsafe {
        DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &mut value as *mut u32 as _, 4).is_ok()
            && value != 0
    }
}

fn client(hwnd: HWND) -> RECT {
    let mut rect = RECT::default();
    let mut origin = POINT::default();
    unsafe {
        _ = GetClientRect(hwnd, &mut rect);
        _ = ClientToScreen(hwnd, &mut origin);
    }
    RECT {
        left: origin.x,
        top: origin.y,
        right: origin.x + rect.right,
        bottom: origin.y + rect.bottom,
    }
}

/// The process's largest visible, unowned, uncloaked top-level window.
fn find(pid: u32) -> Option<HWND> {
    struct Search {
        pid: u32,
        best: Option<(HWND, i64)>,
    }
    unsafe extern "system" fn visit(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let search = unsafe { &mut *(lparam.0 as *mut Search) };
        let mut pid = 0;
        unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
        if pid == search.pid
            && unsafe { IsWindowVisible(hwnd) }.as_bool()
            && unsafe { GetWindow(hwnd, GW_OWNER) }.is_err()
            && !cloaked(hwnd)
        {
            let rect = client(hwnd);
            let area = i64::from(rect.right - rect.left) * i64::from(rect.bottom - rect.top);
            if area >= 100 * 100 && search.best.is_none_or(|(_, best)| area > best) {
                search.best = Some((hwnd, area));
            }
        }
        TRUE
    }
    let mut search = Search { pid, best: None };
    unsafe {
        _ = EnumWindows(Some(visit), LPARAM(&mut search as *mut Search as isize));
    }
    search.best.map(|(hwnd, _)| hwnd)
}

fn differences(a: &Frame, b: &Frame) -> Option<usize> {
    if a.width != b.width || a.height != b.height {
        return None;
    }
    Some(
        a.lum
            .iter()
            .zip(&b.lum)
            .filter(|(x, y)| x.abs_diff(**y) > LEVEL)
            .count(),
    )
}

fn bounds(a: &Frame, b: &Frame) -> Value {
    let (mut left, mut top, mut right, mut bottom) = (u32::MAX, u32::MAX, 0, 0);
    if a.width == b.width && a.height == b.height {
        for (index, (x, y)) in a.lum.iter().zip(&b.lum).enumerate() {
            if x.abs_diff(*y) > LEVEL {
                let (col, row) = (index as u32 % a.width, index as u32 / a.width);
                left = left.min(col);
                top = top.min(row);
                right = right.max(col + 1);
                bottom = bottom.max(row + 1);
            }
        }
    }
    if left == u32::MAX {
        return Value::Null;
    }
    json!([left * SCALE, top * SCALE, right * SCALE, bottom * SCALE])
}

impl Capture {
    /// Waits up to `timeout` ms for a composed desktop image; `None` when the image is unchanged.
    fn next(&mut self, timeout: u32) -> Result<Option<Frame>> {
        let mut info = DXGI_OUTDUPL_FRAME_INFO::default();
        let mut resource = None;
        let output = &self.output;
        match unsafe {
            output
                .duplication
                .AcquireNextFrame(timeout, &mut info, &mut resource)
        } {
            Ok(()) => {}
            Err(error) if error.code() == DXGI_ERROR_WAIT_TIMEOUT => {
                self.stats[0] += 1;
                return Ok(None);
            }
            Err(error) => return Err(error),
        }
        let result = if info.LastPresentTime == 0 {
            self.stats[1] += 1;
            Ok(None)
        } else {
            self.stats[2] += 1;
            self.read(resource.unwrap().cast()?)
                .map(|()| Some(self.frame(info.LastPresentTime)))
        };
        unsafe { self.output.duplication.ReleaseFrame()? };
        result
    }

    fn read(&mut self, texture: ID3D11Texture2D) -> Result<()> {
        let rect = client(self.hwnd);
        let left = (rect.left - self.output.origin.x).clamp(0, self.output.size.0) as u32;
        let top = (rect.top - self.output.origin.y).clamp(0, self.output.size.1) as u32;
        let right = (rect.right - self.output.origin.x).clamp(0, self.output.size.0) as u32;
        let bottom = (rect.bottom - self.output.origin.y).clamp(0, self.output.size.1) as u32;
        let (width, height) = (
            right.saturating_sub(left).max(1),
            bottom.saturating_sub(top).max(1),
        );
        unsafe {
            if self
                .staging
                .as_ref()
                .is_none_or(|(_, w, h)| (*w, *h) != (width, height))
            {
                let desc = D3D11_TEXTURE2D_DESC {
                    Width: width,
                    Height: height,
                    MipLevels: 1,
                    ArraySize: 1,
                    Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                    SampleDesc: DXGI_SAMPLE_DESC {
                        Count: 1,
                        Quality: 0,
                    },
                    Usage: D3D11_USAGE_STAGING,
                    BindFlags: 0,
                    CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32,
                    MiscFlags: 0,
                };
                let mut staging = None;
                self.output
                    .device
                    .CreateTexture2D(&desc, None, Some(&mut staging))?;
                self.staging = Some((staging.unwrap(), width, height));
            }
            let staging = &self.staging.as_ref().unwrap().0;
            let region = D3D11_BOX {
                left,
                top,
                front: 0,
                right: left + width,
                bottom: top + height,
                back: 1,
            };
            let context = &self.output.context;
            context.CopySubresourceRegion(staging, 0, 0, 0, 0, &texture, 0, Some(&region));
            let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
            context.Map(staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))?;
            let row = width as usize * 4;
            self.pixels.resize(row * height as usize, 0);
            for y in 0..height as usize {
                let source = (mapped.pData as *const u8).add(y * mapped.RowPitch as usize);
                std::ptr::copy_nonoverlapping(source, self.pixels[y * row..].as_mut_ptr(), row);
            }
            context.Unmap(staging, 0);
        }
        self.width = width;
        self.height = height;
        Ok(())
    }

    fn frame(&self, qpc: i64) -> Frame {
        let (width, height) = (self.width / SCALE, self.height / SCALE);
        let mut lum = vec![0; (width * height) as usize];
        let row = self.width as usize * 4;
        for y in 0..height as usize {
            for x in 0..width as usize {
                let mut sum = 0u32;
                for dy in 0..SCALE as usize {
                    let base = (y * SCALE as usize + dy) * row + x * SCALE as usize * 4;
                    for pixel in self.pixels[base..base + SCALE as usize * 4]
                        .as_chunks::<4>()
                        .0
                    {
                        sum +=
                            u32::from(pixel[0]) + 5 * u32::from(pixel[1]) + 2 * u32::from(pixel[2]);
                    }
                }
                lum[y * width as usize + x] = (sum / (8 * SCALE * SCALE)) as u8;
            }
        }
        Frame {
            qpc,
            width,
            height,
            lum,
        }
    }

    /// Returns the latest frame once nothing significant has changed for `quiet` ms.
    fn quiet(
        &mut self,
        mut current: Frame,
        quiet: f64,
        limit: f64,
        freq: i64,
    ) -> Result<(Frame, bool)> {
        let start = now();
        let mut changed = start;
        loop {
            if let Some(frame) = self.next(10)? {
                if differences(&current, &frame).is_none_or(|count| count >= SIGNIFICANT) {
                    changed = now();
                }
                current = frame;
            }
            let at = now();
            if ms(at - changed, freq) >= quiet {
                return Ok((current, true));
            }
            if ms(at - start, freq) >= limit {
                return Ok((current, false));
            }
        }
    }

    fn png(&self, path: &str) -> std::result::Result<(), String> {
        let file = std::fs::File::create(path).map_err(|e| e.to_string())?;
        let mut encoder = png::Encoder::new(std::io::BufWriter::new(file), self.width, self.height);
        encoder.set_color(png::ColorType::Rgb);
        encoder.set_depth(png::BitDepth::Eight);
        let rgb: Vec<u8> = self
            .pixels
            .as_chunks::<4>()
            .0
            .iter()
            .flat_map(|p| [p[2], p[1], p[0]])
            .collect();
        let mut writer = encoder.write_header().map_err(|e| e.to_string())?;
        writer.write_image_data(&rgb).map_err(|e| e.to_string())
    }
}

fn ms(ticks: i64, freq: i64) -> f64 {
    ticks as f64 * 1000.0 / freq as f64
}

fn send(kind: &str) -> bool {
    let input = |flags, data| INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT {
                dx: 0,
                dy: 0,
                mouseData: data,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let key = |flags| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: VK_X,
                wScan: unsafe { MapVirtualKeyW(u32::from(VK_X.0), MAPVK_VK_TO_VSC) } as u16,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let inputs = match kind {
        "wheel" => vec![input(MOUSEEVENTF_WHEEL, (-120i32) as u32)],
        _ => vec![key(KEYBD_EVENT_FLAGS(0)), key(KEYEVENTF_KEYUP)],
    };
    unsafe { SendInput(&inputs, size_of::<INPUT>() as i32) as usize == inputs.len() }
}

fn latency(
    capture: &mut Capture,
    current: Frame,
    kind: &str,
    count: usize,
    freq: i64,
) -> Result<Value> {
    let mut samples = Vec::new();
    let mut unsettled = 0;
    let mut saved = POINT::default();
    if kind == "wheel" {
        let rect = client(capture.hwnd);
        unsafe {
            _ = GetCursorPos(&mut saved);
            SetCursorPos((rect.left + rect.right) / 2, (rect.top + rect.bottom) / 2)?;
        }
    }
    let mut current = current;
    let mut error = Value::Null;
    for _ in 0..count {
        let (reference, settled) = capture.quiet(current, 300.0, 3000.0, freq)?;
        unsettled += usize::from(!settled);
        if unsafe { GetForegroundWindow() } != capture.hwnd {
            error = json!("window lost foreground");
            current = reference;
            break;
        }
        let start = now();
        if !send(kind) {
            error = json!("SendInput was blocked");
            current = reference;
            break;
        }
        let mut sample = Value::Null;
        current = reference.clone();
        while ms(now() - start, freq) < 5000.0 {
            if let Some(frame) = capture.next(5)? {
                let response = frame.qpc > start
                    && differences(&reference, &frame).is_none_or(|n| n >= SIGNIFICANT);
                current = frame;
                if response {
                    sample = json!(ms(current.qpc - start, freq));
                    break;
                }
            }
        }
        samples.push(sample);
    }
    _ = capture.quiet(current, 300.0, 3000.0, freq)?;
    if kind == "wheel" {
        unsafe { _ = SetCursorPos(saved.x, saved.y) };
    }
    Ok(
        json!({ "kind": kind, "samples_ms": samples, "unsettled_before_input": unsettled, "error": error }),
    )
}

fn main() -> Result<()> {
    unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)? };
    let prefix = std::env::args()
        .nth(1)
        .expect("usage: compare-probe <output prefix>");
    let freq = frequency();
    let mut outputs = outputs()?;
    let (sender, commands) = mpsc::channel::<String>();
    std::thread::spawn(move || {
        for line in std::io::stdin().lock().lines() {
            let Ok(line) = line else { break };
            if sender.send(line).is_err() {
                break;
            }
        }
    });
    let say = |text: &str| {
        let mut out = std::io::stdout().lock();
        _ = writeln!(out, "{text}");
        _ = out.flush();
    };
    say("ready");
    let mut report = json!({ "status": "failed", "scale": SCALE, "level": LEVEL,
        "settled_fraction": SETTLED, "significant_pixels": SIGNIFICANT });
    let write = |report: &Value| {
        std::fs::write(
            format!("{prefix}.probe.json"),
            serde_json::to_string_pretty(report).unwrap(),
        )
        .unwrap();
    };
    let line = commands.recv().unwrap_or_else(|_| "stop".into());
    let mut words = line.split_whitespace();
    if words.next() != Some("launch") {
        report["error"] = json!("stopped before launch");
        write(&report);
        return Ok(());
    }
    let pid = words.next().unwrap().parse::<u32>().unwrap();
    let launch = words.next().unwrap().parse::<i64>().unwrap();
    let hwnd = loop {
        if let Some(hwnd) = find(pid) {
            break hwnd;
        }
        if let Ok(line) = commands.try_recv()
            && line.starts_with("stop")
        {
            report["error"] = json!("no visible window");
            write(&report);
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(1));
    };
    report["window_found_ms"] = json!(ms(now() - launch, freq));
    let monitor = unsafe { MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST) };
    report["outputs"] = json!(
        outputs
            .iter()
            .map(|o| json!([
                o.monitor.0 as isize,
                o.origin.x,
                o.origin.y,
                o.size.0,
                o.size.1
            ]))
            .collect::<Vec<_>>()
    );
    report["window_monitor"] = json!(monitor.0 as isize);
    let Some(index) = outputs.iter().position(|o| o.monitor == monitor) else {
        report["error"] = json!("window monitor is not a duplicated output");
        write(&report);
        return Ok(());
    };
    let mut capture = Capture {
        output: outputs.swap_remove(index),
        hwnd,
        staging: None,
        pixels: Vec::new(),
        width: 0,
        height: 0,
        stats: [0; 3],
    };
    let mut frames: Vec<Frame> = Vec::new();
    let mut anchor: Option<Frame> = None;
    let command = loop {
        match commands.try_recv() {
            Ok(line) => break line,
            Err(mpsc::TryRecvError::Disconnected) => break "stop".into(),
            Err(mpsc::TryRecvError::Empty) => {}
        }
        // Capturing stops once content has been settled for STOP_MS, so the probe does not
        // copy frames during the target's CPU observation.
        if let Some(since) = &anchor
            && ms(now() - since.qpc, freq) > STOP_MS
        {
            report["capture_stopped_ms"] = json!(ms(now() - launch, freq));
            break commands.recv().unwrap_or_else(|_| "stop".into());
        }
        if let Some(frame) = capture.next(16)? {
            let limit = (SETTLED * frame.lum.len() as f64) as usize;
            if anchor
                .as_ref()
                .is_none_or(|a| differences(a, &frame).is_none_or(|n| n > limit))
            {
                anchor = Some(frame.clone());
            }
            if frames
                .last()
                .is_none_or(|last| differences(last, &frame) != Some(0))
            {
                frames.push(frame);
            }
        }
    };
    let screenshot = format!("{prefix}.png");
    report["screenshot"] = match capture.png(&screenshot) {
        Ok(()) => json!(
            std::path::Path::new(&screenshot)
                .file_name()
                .unwrap()
                .to_string_lossy()
        ),
        Err(error) => json!({ "error": error }),
    };
    report["client_pixels"] = json!([capture.width, capture.height]);
    report["frames"] = json!(frames.len());
    report["acquired"] = json!(capture.stats);
    if let Some(last) = frames.last().cloned() {
        let first = frames[0].qpc;
        report["first_frame_ms"] = json!(ms(first - launch, freq));
        let limit = (SETTLED * last.lum.len() as f64) as usize;
        let mut settled = frames.len() - 1;
        while settled > 0 && differences(&frames[settled - 1], &last).is_some_and(|n| n <= limit) {
            settled -= 1;
        }
        report["settled_ms"] = json!(ms(frames[settled].qpc - launch, freq));
        report["settled_frame"] = json!(settled);
        if settled > 0 {
            let before = &frames[settled - 1];
            report["last_unsettled"] = json!({
                "ms": ms(before.qpc - launch, freq),
                "changed_pixels": differences(before, &last),
                "bounds": bounds(before, &last),
            });
        }
        let mut command = command;
        if command.starts_with("latency") {
            let mut words = command.split_whitespace().skip(1);
            let kind = words.next().unwrap();
            let count = words.next().unwrap().parse().unwrap();
            report["latency"] = latency(&mut capture, last, kind, count, freq)?;
            say("done");
            command = commands.recv().unwrap_or_else(|_| "stop".into());
        }
        if command.starts_with("stop") {
            report["status"] = json!("available");
        } else {
            report["error"] = json!(format!("unexpected command: {command}"));
        }
    } else {
        report["error"] = json!("no frames captured");
        if command.starts_with("latency") {
            say("done");
        }
    }
    write(&report);
    Ok(())
}
