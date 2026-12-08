//! Smoke test for the uinput backend through `InputEmulation`, the same entry
//! point lan-mouse's service uses: relative motion (+100,+50 in 10 steps, then
//! +20,-10 in 40 sub-pixel steps; total +120,+40),
//! one scroll notch down (discrete120) plus smooth scroll, and a Shift tap.
//!
//! cargo run -p input-emulation --features uinput --example uinput_smoke [settle_ms]

use input_emulation::{Backend, InputEmulation};
use input_event::{Event, KeyboardEvent, PointerEvent};
use std::time::Duration;

const KEY_LEFTSHIFT: u32 = 42;

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let settle = std::env::args()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(1500);
    let mut emu = InputEmulation::new(Some(Backend::Uinput)).await?;
    emu.create(0).await;
    // give the compositor time to open the new device
    tokio::time::sleep(Duration::from_millis(settle)).await;

    for _ in 0..10 {
        let e = PointerEvent::Motion { time: 0, dx: 10., dy: 5. };
        emu.consume(Event::Pointer(e), 0).await?;
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    println!("sent motion +100,+50");

    // sub-pixel motion (touchpads, slow movement): 40 x (+0.5, -0.25) = (+20, -10)
    for _ in 0..40 {
        let e = PointerEvent::Motion { time: 0, dx: 0.5, dy: -0.25 };
        emu.consume(Event::Pointer(e), 0).await?;
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    println!("sent fractional motion 40 x (+0.5,-0.25) = +20,-10");

    let e = PointerEvent::AxisDiscrete120 { axis: 0, value: 120 };
    emu.consume(Event::Pointer(e), 0).await?;
    println!("sent scroll down (discrete120 = 120)");
    tokio::time::sleep(Duration::from_millis(100)).await;
    for _ in 0..2 {
        let e = PointerEvent::Axis { time: 0, axis: 0, value: -7.5 };
        emu.consume(Event::Pointer(e), 0).await?;
    }
    println!("sent smooth scroll up (2 x -7.5 = one notch)");
    tokio::time::sleep(Duration::from_millis(100)).await;

    for state in [1, 0] {
        let e = KeyboardEvent::Key { time: 0, key: KEY_LEFTSHIFT, state };
        emu.consume(Event::Keyboard(e), 0).await?;
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    println!("sent shift tap");

    tokio::time::sleep(Duration::from_millis(300)).await;
    emu.terminate().await;
    Ok(())
}
