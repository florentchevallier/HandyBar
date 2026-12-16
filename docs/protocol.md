# Controller protocols

What is known about each controller, from Bluetooth logs taken with real devices and from unofficial projects. Nothing here comes from manufacturer documentation. Each section says how sure we are.

Message format shared by the Zwift controllers: one type byte, then protobuf-style fields (`key = field number << 3 | wire type`, integers as varints). Wire type 0 is a plain integer, wire type 2 a length-prefixed block.

## Zwift Click (first version)

Tested: hardware A.0, firmware 1.1.0. **Supported by HandyBar.**

- Advertised name: "Zwift Click".
- Manufacturer data (reported by unofficial projects, not checked in our logs yet): company identifier `0x094A` (Zwift, Inc.), first byte `0x09` for the Click. The same byte tells the Click V2 sides apart, see below.
- Services: battery `0x180F`, device information `0x180A` ("Zwift Inc"), and the Zwift service `00000001-19CA-4651-86E5-FA29DCDD09D1` with:
  - `00000002`: notify, the button messages;
  - `00000003`: write, the handshake;
  - `00000004`: read + indicate, answers the handshake with the same text;
  - `00000005`, `00000006`: nothing seen.
- Handshake: write the ASCII text `RideOn` (`52 69 64 65 4F 6E`) to `00000003`. The Click stays silent until then.
- Button message: `37 08 a 10 b`. Field 1 (`a`) is the "+" button, field 2 (`b`) the "−" button: 1 at rest, 0 while pressed. Swift Click decodes a missing field as 0 (pressed, the protobuf default); we have always seen both fields. A burst of about 10 messages, about 100 ms apart, follows each change; the state is repeated while a button is held.
- Battery: `19 10 xx`, level in %, about every 5 s. The level is not reliable: the same Click reported 12 % on 2026-12-15 and 93 % the next day, without a battery change. On 2026-12-16 it went from 93 % to 25 % between two connections two minutes apart, then stayed at 25 % over the next two connections. The cause is not known; a cell voltage that sags in use and recovers at rest is one possibility, not checked. One low reading does not mean an empty battery.
- Sleep: once disconnected and left alone, the Click goes to sleep by itself and can no longer be reached until a button is pressed (seen in regular use; the delay was not measured).
- Caution: the Zwift Hub trainer exposes the same Zwift service. Connecting to it as if it were a controller takes the control away from the trainer app, so HandyBar only accepts names starting with "Zwift Click".

## Zwift Ride

Tested twice: hardware B.0, firmware 1.2.0 on both sides. First from a log taken with a diagnostic page, then with the guided test of `tools/ride-diagnostic.swift` on macOS 11.7 (2026-12-11), which confirmed every button and both paddles. **Supported by HandyBar after build 19, not yet tested with a Ride.**

### Devices

- Two separate Bluetooth devices, the left and the right controller, both named "Zwift Ride". Each can be connected on its own.
- Manufacturer data: company identifier `0x094A`, then `0x08` for the left side and `0x07` for the right side (for example `4a 09 08 c4 0e` and `4a 09 07 87 e2`). This byte tells the sides apart before connecting.
- The left side is the primary module: it relays every input of the right side (buttons and paddle) on its own connection, in its own 4-slot frames. The right side only sends its own inputs. One connection to the left side is enough to read the whole Ride; with both sides connected, each right-side input arrives twice.
- When the right side is turned off, the left side sends a `0x2a` message with the text "Secondary disconnected". With the left side off, the right side keeps working on its own connection.

### Services and handshake

- Both sides use service `0xFC82` and answer the `RideOn` handshake. No encryption was seen. Characteristic `00000003` accepts the handshake (write without response), `00000004` indicates the `RideOn` reply, and `00000002` notifies the messages below. Characteristic `00000006` is readable, writable and supports indications. Standard battery (`0x180F`) and device information (`0x180A`, "Zwift Inc") services are also present.
- Right after `RideOn`, each side sends one or two `0x2a` status messages, for example `2a 08 03 12 10 12 0e 08 18 10 00 18 90 03 22 05 ff ff ff ff 1f`. Their meaning is not known; they carry no input.

### Messages on `00000002`

- `0x15` (one byte): keepalive. `19 10 xx`: battery in %, about every 5 s, as on the Click.
- `0x2a`: status and text messages (see above).
- `0x23`: inputs. Sent only when something changes, then repeated once or twice; nothing is sent at rest, not even a neutral frame after connecting. Field 1 is a 32-bit mask in inverted logic: all bits at 1 = nothing pressed, a bit at 0 = that button pressed. All bits confirmed on 2026-12-11:

| Bit | Left controller | Bit | Right controller |
|---|---|---|---|
| 0 | D-pad left | 4 | A |
| 1 | D-pad up | 5 | B |
| 2 | D-pad right | 6 | Y |
| 3 | D-pad down | 7 | Z |
| 8 | Side button, top | 12 | Side button, top |
| 9 | Side button, middle | 13 | Side button, middle |
| 10 | Side button, bottom | 14 | Side button, bottom |
| 11 | Power button | 15 | Power button |

- Analog paddles: after the mask, length-prefixed blocks `1A length 08 N 10 V`: slot `N`, value `V` in zigzag encoding, from -100 to +100 (`C8 01` = +100, `C7 01` = -100). The left side's frames carry 4 slots, the right side's frames 2. Slot 0 is the left paddle, slot 1 the right paddle (also in the left side's relayed frames); slots 2 and 3 never moved.
- Sign: positive means toward the rider's right on both paddles. Left paddle: inward +100, outward -100. Right paddle: inward -100, outward +100. A push ramps through intermediate values to ±100 in about 200 ms, then back to 0, with small bounces (±1 or ±2) at the end: a threshold is needed before acting.
- The paddles are very sensitive: during one press of the left lower side button, slot 0 also reached -100 because the paddle was brushed while finding the button (the tester's report). Paddle actions should need a deliberate push, for example a high threshold, so that pressing a nearby button does not trigger them.
- A held control repeats the same state: react to changes, not to each message.

### Power and reconnection

- Turning a side off shows its power bit pressed, then the connection drops about 3.5 s later ("connection timed out"). After waking, the side advertises again, accepts `RideOn` again and works at once.

### Capture

On macOS 13 or later, use **Controller Diagnostics…** in the HandyBar menu and choose Zwift Ride. On an older Mac, compile and run `tools/ride-diagnostic.swift` in Terminal (`swiftc ride-diagnostic.swift -o ride-diagnostic && ./ride-diagnostic`): the same guided test, with explicit side, direction and repeat count for the paddles, a per-step summary of the buttons and paddle movements seen, and a report saved on the Desktop. Both send only the `RideOn` handshake.

## Zwift Click V2

No capture from a Click V2 has been verified by us yet. **Not supported.** Everything below comes from unofficial projects (read in December 2026, protocol facts only, no code reused):
[Swift Click](https://github.com/benoitzelsmann/swift-click) (GPL-3.0),
[BikeControl](https://github.com/jonasbark/swiftcontrol) (non-commercial licence),
[clickbridge](https://github.com/jasasonc/clickbridge) (GPL-3.0),
[zwift-click-keyboard-mapper](https://github.com/nrbz467bct-dot/zwift-click-keyboard-mapper) (MIT) and
[openbridge-zwift-v2](https://github.com/mykrem/openbridge-zwift-v2) (no licence). Where they disagree, it is said.

### Identification

- Two Bluetooth devices, the left and the right side, like the Ride. The [Click V2 overview](https://zwiftinsider.com/click-v2-announced/) reports one connection for the two bridged sides; the projects above all connect to each side separately.
- Manufacturer data, company `0x094A`, first byte: `0x0A` = right side, `0x0B` = left side (`0x09` = first Click). Swift Click, BikeControl and clickbridge agree. A name filter on "Zwift Click" alone cannot tell the sides apart, nor the Click V2 from the first Click.
- Service `0xFC82` on recent firmware, `00000001-19CA-4651-86E5-FA29DCDD09D1` on older firmware; the characteristics `00000002` (notify), `00000003` (write) and `00000004` (indicate) are the same as on the Click and the Ride.

### Handshake and keepalive

- Swift Click writes `RideOn` only, as for the first Click.
- clickbridge and the keyboard mapper write `RideOn` followed by `02 03`. The mapper then writes `00 08 00` and `00 08 10`, and repeats `00 08 10` every 5 s as a keepalive.
- Which one is needed is not known.

### Buttons

Message type `0x23`, field 1 is an active-low bit mask as on the Ride (idle frame `23 08 FF FF FF FF 0F`). All projects agree on these bits, which match the Ride table above:

| Bit | Left side | Bit | Right side |
|---|---|---|---|
| 0 | D-pad left | 4 | A |
| 1 | D-pad up | 5 | B |
| 2 | D-pad right | 6 | Y |
| 3 | D-pad down | 7 | Z |
| 8 | − | 12 | + |

Battery: `19 10 xx`, as on the Click.

### The left side lock (disputed)

- Swift Click and the BikeControl developer say the left side stays locked until the Zwift app has it unlocked by Zwift's servers, about once a day, with a signed challenge that cannot be reproduced offline. The right side is never locked. Swift Click therefore supports the right side only.
- clickbridge reports both sides working for full rides on several days without the Zwift app installed.
- Signs of a locked side, from clickbridge: the Zwift service is missing after connection, or the side sends `FF 05 00 EA 05` or `FF 05 00 FA 05` and goes quiet. Writing `0x18` (reset, see below) gives it another short working period.
- Some apps unlock the left side through Zwift's private server endpoints with the user's account. The BikeControl developer says this breaks Zwift's terms of use. HandyBar will not do that: if a side is locked, it says so.

### Sleep

- Swift Click reports that the right side sleeps after about 60 s without input, and that neither battery reads nor a periodic `RideOn` prevent it. After 45 s without input, it writes `0x18` to `00000003`: the side restarts (a volatile reboot, not a reset of its settings) and is connected again. It does not do this with the first Click, which is left to sleep and found again on the next press.
- Swift Click also has an experimental "keep awake" mode for firmware 1.2.0 that uses the firmware update service (`00000100` and `00000102`) and can erase the secondary firmware slot. HandyBar will not use it.

### Capture

To capture a Click V2, use **Controller Diagnostics…** in the HandyBar menu and choose Click V2: the guided test checks four arrows and minus on the left, Y/A/B/Z and plus on the right, and logs whether both sides send data. Only the `RideOn` handshake is sent. Share the result with **Copy Diagnostic Report**. What to look for first: the manufacturer byte of each side, whether a plain `RideOn` is enough, whether the left side answers, and how long a side stays awake without input.
