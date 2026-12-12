# wifi-mode

A small Bash tool for Linux that switches a Wi-Fi card between managed and monitor
mode, scans for APs, and sends deauthentication frames. It drives one card, needs no
daemon, and puts the card back into managed mode when it exits — including on Ctrl-C.

Most of the tool exists because getting monitor mode and injection to work on a
Realtek `rtw89` card is not obvious. Those notes are below, since they explain why the
code looks the way it does.

> Only the Realtek RTL8922AE has been tested. Every other chip in the module table is
> an expectation, not a result. Run `wifi-mode diag` on your own hardware to know.

## Why the rtw89 path is different

The test card is a Realtek RTL8922AE (`rtw89_8922ae`). On paper it supports monitor
mode. In practice it failed in three separate ways:

1. **Retyping the base card into monitor is deaf.** `iw dev wlo1 set type monitor`
   returns success, then the interface receives nothing and transmits nothing, even
   sitting next to a strong AP. A monitor *vif* is what works:

   ```bash
   ip link set wlo1 down
   iw dev wlo1 interface add wlo1mon type monitor
   ip link set wlo1mon up
   iw dev wlo1mon set channel <ch>
   ```

   The card's phy lists monitor in no valid interface combination and allows a single
   channel, so a vif only comes up cleanly with the base down. That is the sequence the
   script builds. Cards that refuse a vif fall back to retyping the base.

2. **`mdk4 d` only deauths clients it sees transmitting.** Point it at an idle AP (a
   phone hotspot with nothing connected) and it sends nothing, with no error. The
   default engine is therefore `aireplay-ng`, which sends a broadcast deauth and a
   directed one per discovered client, so frames go out even against a quiet AP.

3. **scapy `sendp` doesn't transmit on this chip.** The frames are built and dropped
   before they reach the radio; the driver's tx counter does not move. `aireplay-ng`
   does radiate here, so it is the injector.

`wifi-mode diag` checks this directly: it tunes to a busy channel and runs
`aireplay-ng --test`, which needs real APs to answer injected probes. That is a real air
test, not a read of the tool's own send queue.

## Requirements

- Linux with `iw` and `iproute2`
- `wireless-tools` (`iwconfig`) for old-driver fallbacks
- `aircrack-ng` (`aireplay-ng`) — the injector
- `tcpdump` — watch and client discovery
- `sudo`
- optional: `mdk4` (the `-m` engine) and `python3` + `scapy` (parse captures for client discovery)
- a card that does monitor mode **and** injects

## Supported Wi-Fi modules

Only the RTL8922AE has actually been tested. Every other row is a reasoned guess from
the driver family, not a test. If a row says it works, it still might not — run `diag`.

`yes` = expected to work, `maybe` = varies by build, `no` = expected to fail.

| chipset (driver) | monitor | injection | tested | notes |
|---|:---:|:---:|---|---|
| **Realtek RTL8922AE** (`rtw89_8922ae`) | yes | yes | **yes** | Base retype is deaf; a base-down monitor vif does both. About 128 beacons/4 s, `--test` 30/30. |
| Intel AX200 / AX210 / AX211 (`iwlwifi`) | yes | yes | no | Mainstream; monitor vif and injection normally fine. |
| Intel older 802.11ac (`iwlwifi`) | yes | maybe | no | Monitor fine; injection varies by firmware. |
| Atheros AR9271 (`ath9k_htc`, USB) | yes | yes | no | Classic research dongle; injection is its purpose. |
| Atheros ath10k / ath11k (QCA6174, QCA9377) | yes | yes | no | Good on both. |
| MediaTek MT7921 / MT7922 / MT7612U (`mt76`) | yes | yes | no | Solid monitor and injection. |
| Realtek rtw88 (RTL8821CE / 8822CE / 8822BU) | yes | maybe | no | Monitor vif usually works; TX depends on the driver build. |
| Realtek USB RTL8812AU / RTL8821AU | maybe | maybe | no | Needs the out-of-tree aircrack-ng driver; stock module is often RX-only. |
| Realtek USB RTL8188 / RTL8192 | maybe | no | no | Usually capture-only. |
| Broadcom `wl` / `bcmwl` (proprietary) | no | no | no | No monitor, no injection. |
| Broadcom `brcmfmac` (in-kernel) | maybe | no | no | Monitor sometimes, injection no. |
| Ralink rt2800usb / rt2x00 | maybe | maybe | no | Varies by model. |
| Internal laptop card passed into a VM | no | no | no | A PCIe/SoC radio can't be handed to a VM; use a USB adapter. |

Injection, not monitor, is the real gate. Receiving only needs the driver to hand
frames up in promiscuous mode; injecting needs a raw TX path many drivers don't expose.
If `diag` reports "injection not confirmed", the adapter drops TX — use an AR9271,
MT7612U, or RTL8812AU with the aircrack-ng driver.

## Platform support

This is a Linux tool. Windows and macOS have no userland path to 802.11 injection, so
there is nothing to port — the limit is the OS, not the language.

| OS | native | how to run |
|---|---|---|
| Linux | yes | run `wifi-mode` directly. |
| Windows 11 | no | no userland injection (Npcap captures only; WSL2 has no wireless). Use a live Linux USB, a Linux VM with a USB adapter passed through, or a hardware deauther. |
| macOS (Intel / Apple Silicon) | no | built-in Wi-Fi captures but won't inject, and the script can't run on macOS anyway. Use an external USB adapter (RTL8812AU + a userspace macOS driver) or a Linux VM with USB passthrough. On Apple Silicon the internal Wi-Fi can't be passed to a VM, so a USB adapter is required. |

The chipset decides whether deauth works, not the laptop brand or the OS.

## Install

```bash
git clone https://github.com/Nurmuhammad-Xusanov/wifi-mode.git
cd wifi-mode
./install.sh
```

`install.sh` symlinks the script into `~/.local/bin` so `wifi-mode` is on `PATH` and
stays in sync with the copy in the repo:

```
~/.local/bin/wifi-mode -> <repo>/wifi-mode
```

Or copy it yourself:

```bash
install -Dm755 wifi-mode ~/.local/bin/wifi-mode
```

## Usage

```
wifi-mode                 interactive menu
wifi-mode status          adapter / mode / channel / driver / tools
wifi-mode scan [pattern]  list nearby APs (optional SSID filter)
wifi-mode mon [iface]     switch to monitor mode
wifi-mode managed [iface] back to managed + NetworkManager
wifi-mode deauth          scan, pick targets, fire
wifi-mode deauth -a BSSID -c CH [-n ROUNDS] [-m]
wifi-mode watch [pcap]    capture deauth/auth frames to prove they leave
wifi-mode diag            RX + injection check
wifi-mode reset [iface]   force a clean managed state on a stuck card
wifi-mode clean           delete temp files + stray monitor vifs
wifi-mode --dry-run <sub> print the commands, touch nothing
```

It elevates itself with `sudo` (except `status`) and restores the card on exit.

### Scan for targets

```bash
wifi-mode scan            # everything
wifi-mode scan home       # only SSIDs matching "home"
```

```
 #  SIGNAL  CH  BAND  BSSID              SSID
1    -40.0  2   2.4  ce:5a:c0:0e:c2:e4  <hidden>
4    -64.0  10  2.4  94:00:b0:81:5e:3c  RB korporativ
5    -68.0  7   2.4  1a:19:d6:ec:6e:cb  Muxriddin
18 APs
```

Note the BSSID and channel — deauth needs both.

### Deauth

Interactive, pick targets by number, range, or `all`:

```bash
wifi-mode deauth
```

Or straight at one AP:

```bash
wifi-mode deauth -a 1a:19:d6:ec:6e:cb -c 7 -n 0
```

`-n 0` runs until Ctrl-C and the card is restored for you. `-c` must match the AP's
channel. `-m` switches to the mdk4 engine, which does nothing against an idle AP.

### Watch frames leave

In another terminal, before or during a run:

```bash
wifi-mode watch
```

```
DA:ff:ff:ff:ff:ff:ff SA:1a:19:d6:ec:6e:cb  DeAuthentication: ...
DA:24:b2:b9:40:1d:97 SA:1a:19:d6:ec:6e:cb  DeAuthentication: ...
```

`DA:ff:ff:ff:ff:ff:ff` is a broadcast deauth; `DA:<client>` is a directed one.

### diag

```bash
wifi-mode diag
```

```
  driver  rtw89_8922ae
  type    monitor
  channel 6
  rx      128 beacon(s) in 4s on ch 6
  inject  aireplay-ng --test (real APs must answer injected probes)
  ok injection is working — APs answered injected frames on ch 6
```

If `diag` passes, the card is fine and any "nothing happened" is a target problem.

## How it works

`wifi-mode` is the control plane; `aireplay-ng` is the injector.

- **Mode** — builds a monitor vif with the base card down, then tunes the vif; purges
  stale vifs first.
- **Scan** — `iw dev … scan`, parsed; falls back to NetworkManager's list if `iw` is
  refused.
- **Discovery** — a short `tcpdump` capture, parsed with scapy, to pull the unicast
  MACs actually talking to the target BSSID, so the script can aim `-c <client>`.
- **Engine** — `aireplay-ng`: one broadcast deauth per round plus a directed one per
  learned client.
- **Restore** — a `trap` on exit/interrupt deletes the vif, retypes the base to
  managed, brings it up, unblocks rfkill, reconnects NetworkManager, and cleans temp
  files.

## One card, one role

A single radio does one thing at a time. To deauth an AP's clients the card must be in
monitor on that AP's channel, so it can't also be that AP or a client of it. That's why
deauthing a phone hotspot works (the phone is the AP, the card is a free injector) and
why deauthing the network you're connected to needs a second adapter.

## Measured

On the RTL8922AE:

| check | result |
|---|---|
| Retyped base card (`iw dev wlo1 set type monitor`) | deaf — 0 frames RX in 6 s next to a -40 dBm AP, 0 TX |
| Monitor vif (`wlo1mon`, base down) RX | about 128 beacons in 4 s on channel 6 |
| Injection via `aireplay-ng --test` on the vif | 30/30, 100%, `Found 1 AP` on channel 10 |
| scappy `sendp` TX delta after 25 calls | 0 packets |
| Directed + broadcast deauth at real clients | 38 re-join frames captured (auth/reassoc) |

## Troubleshooting

| symptom | cause | fix |
|---|---|---|
| `set type monitor` → `Operation not permitted` | not root, or a stale vif holds the phy | run through `wifi-mode` (self-elevates), or `wifi-mode reset` |
| Monitor set but `frames 0` / deaf | retyped the base instead of using a vif | `wifi-mode mon` builds `<iface>mon` with the base down |
| mdk4 fires but nothing drops | idle AP; mdk4 is traffic-driven | use the default aireplay engine (drop `-m`) |
| scapy script sends nothing | `sendp` TX dropped on this chip | the engine is aireplay; scapy only parses captures |
| Frames leave, clients stay connected | client ignores broadcast deauth | make it directed — connect the device so discovery learns its MAC |
| Card stuck after a hard kill | leftover `<iface>mon` vif | `wifi-mode reset` then `wifi-mode clean` |
| `diag` says "injection not confirmed" | adapter drops TX (RX-only part) | use an injection-capable adapter |

## Uninstall

```bash
wifi-mode clean
rm ~/.local/bin/wifi-mode
```

## Authorized use

This sends 802.11 deauthentication frames, which disconnects clients from Wi-Fi. Use it
only on networks you own or have written permission to test. Pointing it at a network
you don't control is illegal in most places.

## License

MIT. See [LICENSE](./LICENSE).
