# ElseWhere

Your own app for spoofing location on iPhone, with no jailbreak and no computer
after setup. It is sideloaded with a free Apple ID and needs no special
entitlements (VPN, App Groups).

## How it works

```
ElseWhere ──TCP──▶ 10.7.0.1:62078 ──(LocalDevVPN loops it back)──▶ lockdownd on the same iPhone
               └─ CoreDeviceProxy → RSD → DVT LocationSimulation
```

- The protocol is implemented by the open-source [idevice](https://github.com/jkcoxson/idevice)
  library (Rust, via C FFI).
- The tunnel back to the device itself comes from the free **LocalDevVPN** on the App Store, so
  ElseWhere doesn't need its own Network Extension.
- On first use ElseWhere mounts the Developer Disk Image (bundled in the app, taken
  from Xcode). Apple signs it for the specific iPhone, which requires internet access.
- iOS keeps the spoofed location only while the simulation channel is open. So ElseWhere
  stays in the background using background location (the blue pill in the status bar),
  re-sends the location every 20 seconds and reconnects on its own if the link drops.

## Installation

1. On the iPhone: Settings → Privacy & Security → **Developer Mode** → on, then reboot.
2. Install **LocalDevVPN** from the App Store and turn it on.
3. Install `ElseWhere.ipa` with any sideloading tool (Sideloadly, AltStore,
   SideStore, Feather…).
4. Open ElseWhere → ⚙︎ → "Import pairing file". A regular pairing file
   (`.plist` / `.mobiledevicepairing`) works, for example one made with `idevice_pair`
   or jitterbugpair. You can also open it via "Share → ElseWhere" or
   drop it into the ElseWhere folder in Finder.
5. Tap the map or search for an address → **"Go here"**. "Walk" moves the location to the
   target at the chosen speed. "Reset" restores your real location.

Don't swipe ElseWhere away in the app switcher: when the process dies, the iPhone
returns to the real location.

## Building

Requires Xcode, Homebrew, `rustup` and `xcodegen` (`brew install rustup xcodegen`).

```bash
./scripts/build-idevice.sh   # build idevice for iOS and copy the DDI from Xcode
./scripts/build-ipa.sh       # build an unsigned ElseWhere.ipa
```

To update the DDI for a new iOS: update Xcode and run `build-idevice.sh` again.

## Troubleshooting

The detailed error is shown in ⚙︎ → "Log".

| Error | What to do |
|---|---|
| CoreDeviceProxy / TCP provider | LocalDevVPN is off, or the pairing file is from another device |
| lockdownd session / Pairing file | The pairing file is outdated: trust was reset in iOS. Create a new one |
| Image mount | The phone must be unlocked, online, and have Developer Mode on |
| Location resets after a while | Make sure ElseWhere has location access (needed to run in the background) |
