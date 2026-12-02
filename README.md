# Omninput Screen

The screen apps for the Open Display Protocol ([odp](https://github.com/Ontiqo/odp)): a TV shows a computer's screen
when Omninput (or any ODP host) casts to it, and the remote's keys go back.

- `android/`: Google TV, Android TV and Fire TV (Kotlin, MediaCodec). The protocol is odp's reference receiver
  (Rust), built for Android by `android/build-native.sh`; then `./gradlew assembleDebug`.
- `appletv/`: Apple TV (Swift, UIKit, AVSampleBufferDisplayLayer), with the same receiver as a static library (Rust
  nightly; tvOS is a tier 3 target). On a Mac: `appletv/build.sh sim` or `appletv/build.sh device`.
- `xbox/`: Xbox (Rust, a UWP app over Media Foundation and Direct3D), the same receiver; `xbox/build.ps1` on Windows.
- `tizen/`: Samsung TVs from 2021 (a Tizen web app): odp's web receiver as WebAssembly over the TV's own sockets,
  the picture through Samsung's WASM Player; `tizen/build.sh` (tizen/README.md).
- `webtv/`: LG (webOS) and Hisense (VIDAA) TVs: the Samsung app's receiver and page, with a network part that dials
  the computers (their apps can't listen); `webtv/build.sh` (webtv/README.md).
- `titan/`: Titan OS TVs (Philips, JVC, Sharp): the webtv page with Titan's platform layer, served from a web
  address; `titan/build.sh` (titan/README.md).
- `vizio/`: VIZIO OS (SmartCast) TVs: the webtv page with VIZIO's platform layer, served from a web address;
  `vizio/build.sh` (vizio/README.md).
- `vega/`: Fire TV sticks with Vega OS (a React Native app): the same receiver, linked into a Vega Turbo Module (C++),
  the picture through Vega's W3C Media; `vega/build.sh` on Ubuntu or macOS with Amazon's Vega SDK (vega/README.md).
- `kiosk/`: a Raspberry Pi or a spare PC as a screen of its own: the image build, its services and settings, with the
  Omninput package as the component that shows (kiosk/README.md).

Licence: Mozilla Public License 2.0 (LICENSE); the Omninput name and logo: TRADEMARKS.md.
