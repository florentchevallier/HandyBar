# Controller protocols

What is known about each controller, from Bluetooth logs taken with real devices and from unofficial projects. Nothing here comes from manufacturer documentation. Each section says how sure we are.

Message format shared by the Zwift controllers: one type byte, then protobuf-style fields (`key = field number << 3 | wire type`, integers as varints). Wire type 0 is a plain integer, wire type 2 a length-prefixed block.

## Zwift Click (first version)

Tested: hardware A.0, firmware 1.1.0. **Supported by HandyBar.**

- Advertised name: "Zwift Click".
- Services: battery `0x180F`, device information `0x180A` ("Zwift Inc"), and the Zwift service `00000001-19CA-4651-86E5-FA29DCDD09D1` with:
  - `00000002`: notify, the button messages;
  - `00000003`: write, the handshake;
  - `00000004`: read + indicate, answers the handshake with the same text;
  - `00000005`, `00000006`: nothing seen.
- Handshake: write the ASCII text `RideOn` (`52 69 64 65 4F 6E`) to `00000003`. The Click stays silent until then.
- Button message: `37 08 a 10 b`. Field 1 (`a`) is the "+" button, field 2 (`b`) the "−" button: 1 at rest, 0 while pressed. A burst of about 10 messages, about 100 ms apart, follows each change; the state is repeated while a button is held.
- Battery: `19 10 xx`, level in %, about every 5 s.
- Caution: the Zwift Hub trainer exposes the same Zwift service. Connecting to it as if it were a controller takes the control away from the trainer app, so HandyBar only accepts names starting with "Zwift Click".

## Zwift Ride

Tested once: hardware B.0, firmware 1.2.0, from a log taken with a diagnostic page. **Not supported yet.**

- Two separate Bluetooth devices, the left and the right controller, both named "Zwift Ride". Each needs its own connection.
- Both sides use service `0xFC82` and answer the `RideOn` handshake. No encryption was visible in the diagnostic test. Both diagnostic logs show the UUID suffix `-19ca-4651-86e5-fa29dcdd09d1`. Characteristic `00000003` accepts the handshake (write without response), `00000004` indicates the `RideOn` reply, and `00000002` notifies button frames. Characteristic `00000006` is readable, writable and supports indications. The Chrome logs show truncated IDs `3C2EUCIu…` (left) and `TdCCAVfE…` (right). Capture the macOS peripheral UUIDs separately.
- `0x15` (one byte): keepalive. `0x19`: battery, as on the Click.
- Button message: type `0x23`. Field 1 is a 32-bit mask in inverted logic: all bits at 1 = nothing pressed, a bit at 0 = that button pressed. Bits seen (confirmed by the order the buttons were pressed in):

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

- Analog paddles: after the mask, length-prefixed blocks `1A length 08 N 10 V`: slot `N`, value `V` in zigzag encoding, from -100 to +100 (`C8 01` = +100, `C7 01` = -100). In these captures, the left controller sends 4 slots and only slot 0 moves; the right one sends 2 and only slot 1 moves. The slot counts also differ in neutral frames. The diagnostic reports a side candidate based on this pattern; verify that a neutral frame arrives before any input and repeat after reconnecting. Which physical direction gives which sign is not known yet.
- A held control repeats the same state: react to changes, not to each message.

## Zwift Click V2

Nothing logged yet. Unofficial apps report that it may need to be unlocked through Zwift, or work on one side only without that. To find out, connect it with a diagnostic page that logs every notification (only the `RideOn` handshake is sent) and record each button press in a known order.

The [Click V2 overview](https://zwiftinsider.com/click-v2-announced/) reports one Bluetooth connection for the two bridged modules. The guided test checks four arrows and minus on the left, and Y/A/B/Z and plus on the right, and logs whether both sides emit data over that connection. No protocol capture from a Click V2 has been verified yet.
