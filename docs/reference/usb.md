# USB redirection

A USB device plugged into the phone, tablet or computer you're at shows up on the
remote computer as if it were plugged in there. This is in progress: the `remote-usb`
crate has the wire format, the session messages, the client's engine and the Linux
attach code; nothing calls it yet, and no app offers it.

## How it works

The remote computer runs a virtual USB host controller that speaks USB/IP: vhci-hcd
on Linux (in the mainline kernel), usbip-win2 on Windows (signed drivers, Windows 10
1903 and later). The controller writes USB/IP commands into a local stream socket;
the session carries them to the client, which runs each transfer on the real device
and sends the result back.

```
real device ── client: Backend (usbfs) ── Stub ──┐
                                                 │ session, control kinds 2 and 3
remote computer: vhci-hcd ── socket pair ── Framer
```

Nothing listens on the network. On Linux the computer creates a Unix socket pair and
hands one end to the kernel through `/sys/devices/platform/vhci_hcd.0/attach`
(`port sockfd devid speed`); vhci-hcd asks only for a stream socket. That write needs
root, so it belongs in a small helper reached through polkit. On Windows, usbip-win2
imports from a USB/IP server address, so the computer answers one import
(`OP_REQ_IMPORT`) on a listener bound to 127.0.0.1 for that one attach, then relays.
A Mac computer can't attach devices: a virtual controller needs an entitlement Apple
grants on request.

## In the session

Two kinds on the reliable control channel. Peers that don't know them drop them.

- Kind 2, `UsbMsg` (postcard): `Hello { version }` from the client, `Ready { version,
  refusal }` from the computer, then `Offer(DeviceInfo)`, `Attached { id }` or
  `Refused { id, refusal }`, `Detach { id }` from either side and `Gone { id }` when
  the device is unplugged.
- Kind 3, data: the device id as a big-endian `u32`, then one USB/IP frame. Commands
  go to the client, replies come back.

A frame carries at most `MAX_TRANSFER` (1 MiB less 1 KiB), inside the control
channel's 1 MiB message limit. The data shares the control channel's window with
everything else; a dedicated bulk channel is the next step.

## The client's engine

`stub::Stub` follows Linux's usbip-host, so the controller sees the behaviour it was
written against:

- `SET_CONFIGURATION`, `SET_INTERFACE`, `CLEAR_FEATURE(ENDPOINT_HALT)` and a port
  reset go to the backend's own calls, so the phone's OS keeps a true picture of the
  device. `SET_ADDRESS` is answered without touching it.
- Unlinking a running transfer cancels it, and its result returns as `RET_UNLINK`
  numbered by the unlink. Unlinking one already answered gets `RET_UNLINK` with
  status 0 at once.
- Isochronous transfers (webcams, audio interfaces) are refused with `-ENOSYS` for now.

Statuses are Linux errno values on every platform.

## Rules

- Off until the computer's owner turns on "Let paired devices attach USB devices".
- Never in a view-only session. Hubs are refused.
- The computer shows a notice naming each device as it's attached.
- Every device is detached when the session ends.
