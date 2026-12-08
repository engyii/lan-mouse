//! Input emulation through a virtual evdev device created with /dev/uinput.
//!
//! This works under any compositor that reads input devices through
//! libinput/udev (gamescope, KWin, Mutter, wlroots compositors, Xorg),
//! without a portal or a protocol extension. It needs write access to
//! /dev/uinput (on most distributions: membership of group `input`, or a
//! uaccess ACL).

use std::{
    fs::{File, OpenOptions},
    io::{self, Write},
    mem,
    os::{fd::AsRawFd, unix::fs::OpenOptionsExt},
};

use async_trait::async_trait;
use input_event::{Event, KeyboardEvent, PointerEvent};

use crate::error::{EmulationError, UinputEmulationCreationError};

use super::{Emulation, EmulationHandle};

const EV_SYN: u16 = 0x00;
const EV_KEY: u16 = 0x01;
const EV_REL: u16 = 0x02;
const SYN_REPORT: u16 = 0;
const REL_X: u16 = 0x00;
const REL_Y: u16 = 0x01;
const REL_HWHEEL: u16 = 0x06;
const REL_WHEEL: u16 = 0x08;
const REL_WHEEL_HI_RES: u16 = 0x0b;
const REL_HWHEEL_HI_RES: u16 = 0x0c;
const BUS_VIRTUAL: u16 = 0x06;

/// one wheel notch in hi-res units
const NOTCH_120: i32 = 120;
/// wayland smooth-scroll units per wheel notch (libinput reports 15)
const AXIS_UNITS_PER_NOTCH: f64 = 15.;

/// key codes advertised by the device: keyboard keys (KEY_ESC..KEY_MICMUTE)
/// and mouse buttons (BTN_LEFT..BTN_TASK). Extended keys (0x160 and up) are
/// left out: with them advertised, udev's input_id no longer tags the device
/// ID_INPUT_MOUSE (only ID_INPUT_KEYBOARD), measured on SteamOS 0.5.9.
/// Joystick, gamepad and digitizer ranges are left out for the same reason.
const KEY_RANGES: [(u16, u16); 2] = [(1, 0xff), (0x110, 0x117)];

const fn ioc(dir: u64, nr: u64, size: u64) -> u64 {
    (dir << 30) | (size << 16) | ((b'U' as u64) << 8) | nr
}
const IOC_NONE: u64 = 0;
const IOC_WRITE: u64 = 1;
const UI_DEV_CREATE: u64 = ioc(IOC_NONE, 1, 0);
const UI_DEV_DESTROY: u64 = ioc(IOC_NONE, 2, 0);
const UI_DEV_SETUP: u64 = ioc(IOC_WRITE, 3, mem::size_of::<libc::uinput_setup>() as u64);
const UI_SET_EVBIT: u64 = ioc(IOC_WRITE, 100, mem::size_of::<libc::c_int>() as u64);
const UI_SET_KEYBIT: u64 = ioc(IOC_WRITE, 101, mem::size_of::<libc::c_int>() as u64);
const UI_SET_RELBIT: u64 = ioc(IOC_WRITE, 102, mem::size_of::<libc::c_int>() as u64);

pub(crate) struct UinputEmulation {
    dev: File,
    /// accumulated hi-res scroll (vertical, horizontal) not yet sent as a full notch
    scroll_acc: [i32; 2],
    /// sub-pixel motion (x, y) not yet sent; evdev REL_X/REL_Y are integers
    motion_acc: [f64; 2],
}

fn ioctl_int(dev: &File, req: u64, arg: libc::c_int) -> io::Result<()> {
    match unsafe { libc::ioctl(dev.as_raw_fd(), req as _, arg) } {
        -1 => Err(io::Error::last_os_error()),
        _ => Ok(()),
    }
}

impl UinputEmulation {
    pub(crate) fn new() -> Result<Self, UinputEmulationCreationError> {
        let dev = OpenOptions::new()
            .write(true)
            .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
            .open("/dev/uinput")?;

        ioctl_int(&dev, UI_SET_EVBIT, EV_KEY as _)?;
        ioctl_int(&dev, UI_SET_EVBIT, EV_REL as _)?;
        for rel in [
            REL_X,
            REL_Y,
            REL_WHEEL,
            REL_HWHEEL,
            REL_WHEEL_HI_RES,
            REL_HWHEEL_HI_RES,
        ] {
            ioctl_int(&dev, UI_SET_RELBIT, rel as _)?;
        }
        for (first, last) in KEY_RANGES {
            for key in first..=last {
                ioctl_int(&dev, UI_SET_KEYBIT, key as _)?;
            }
        }

        let mut setup: libc::uinput_setup = unsafe { mem::zeroed() };
        setup.id.bustype = BUS_VIRTUAL;
        setup.id.vendor = 0x1d6b; // Linux Foundation
        setup.id.product = 0x4c4d; // "LM"
        setup.id.version = 1;
        for (dst, src) in setup.name.iter_mut().zip(b"lan-mouse virtual input") {
            *dst = *src as libc::c_char;
        }
        if unsafe { libc::ioctl(dev.as_raw_fd(), UI_DEV_SETUP as _, &setup) } == -1 {
            return Err(io::Error::last_os_error().into());
        }
        if unsafe { libc::ioctl(dev.as_raw_fd(), UI_DEV_CREATE as _) } == -1 {
            return Err(io::Error::last_os_error().into());
        }
        log::info!("created uinput device \"lan-mouse virtual input\"");

        Ok(Self {
            dev,
            scroll_acc: [0, 0],
            motion_acc: [0., 0.],
        })
    }

    fn emit(&mut self, type_: u16, code: u16, value: i32) -> io::Result<()> {
        let mut ev: libc::input_event = unsafe { mem::zeroed() };
        ev.type_ = type_;
        ev.code = code;
        ev.value = value;
        let bytes = unsafe {
            std::slice::from_raw_parts(
                (&ev as *const libc::input_event).cast::<u8>(),
                mem::size_of::<libc::input_event>(),
            )
        };
        self.dev.write_all(bytes)
    }

    fn syn(&mut self) -> io::Result<()> {
        self.emit(EV_SYN, SYN_REPORT, 0)
    }

    /// `v120`: scroll amount in 1/120 notches, in wayland direction
    /// (positive = down / right)
    fn scroll(&mut self, axis: u8, v120: i32) -> io::Result<()> {
        // evdev: positive REL_WHEEL scrolls up, positive REL_HWHEEL scrolls right
        let (idx, hi_res, lo_res, value) = match axis {
            0 => (0, REL_WHEEL_HI_RES, REL_WHEEL, -v120),
            _ => (1, REL_HWHEEL_HI_RES, REL_HWHEEL, v120),
        };
        if value == 0 {
            return Ok(());
        }
        self.emit(EV_REL, hi_res, value)?;
        self.scroll_acc[idx] += value;
        let notches = self.scroll_acc[idx] / NOTCH_120;
        if notches != 0 {
            self.scroll_acc[idx] -= notches * NOTCH_120;
            self.emit(EV_REL, lo_res, notches)?;
        }
        self.syn()
    }
}

impl Drop for UinputEmulation {
    fn drop(&mut self) {
        unsafe {
            libc::ioctl(self.dev.as_raw_fd(), UI_DEV_DESTROY as _);
        }
    }
}

#[async_trait]
impl Emulation for UinputEmulation {
    async fn consume(&mut self, event: Event, _: EmulationHandle) -> Result<(), EmulationError> {
        match event {
            Event::Pointer(PointerEvent::Motion { dx, dy, .. }) => {
                // carry the fractional part over to the next event
                self.motion_acc[0] += dx;
                self.motion_acc[1] += dy;
                let (x, y) = (self.motion_acc[0].trunc(), self.motion_acc[1].trunc());
                self.motion_acc[0] -= x;
                self.motion_acc[1] -= y;
                if x != 0. {
                    self.emit(EV_REL, REL_X, x as i32)?;
                }
                if y != 0. {
                    self.emit(EV_REL, REL_Y, y as i32)?;
                }
                if x != 0. || y != 0. {
                    self.syn()?;
                }
            }
            Event::Pointer(PointerEvent::Button { button, state, .. }) => {
                self.emit(EV_KEY, button as u16, (state != 0) as i32)?;
                self.syn()?;
            }
            Event::Pointer(PointerEvent::Axis { axis, value, .. }) => {
                let v120 = (value / AXIS_UNITS_PER_NOTCH * NOTCH_120 as f64).round() as i32;
                self.scroll(axis, v120)?;
            }
            Event::Pointer(PointerEvent::AxisDiscrete120 { axis, value }) => {
                self.scroll(axis, value)?;
            }
            Event::Keyboard(KeyboardEvent::Key { key, state, .. }) => {
                // lan-mouse key codes are linux evdev codes
                self.emit(EV_KEY, key as u16, (state != 0) as i32)?;
                self.syn()?;
            }
            // modifier state follows from the key events themselves
            Event::Keyboard(KeyboardEvent::Modifiers { .. }) => {}
        }
        Ok(())
    }

    async fn create(&mut self, _: EmulationHandle) {
        // one virtual device is shared by all clients
    }

    async fn destroy(&mut self, _: EmulationHandle) {
        // one virtual device is shared by all clients
    }

    async fn terminate(&mut self) {
        /* the device is destroyed on drop */
    }
}
