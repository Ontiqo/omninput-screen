# Omninput Screen

The screen apps for the Open Display Protocol ([odp](https://github.com/Ontiqo/odp)): a TV shows a computer's screen
when Omninput (or any ODP host) casts to it, and the remote's keys go back.

- `android/`: Google TV, Android TV and Fire TV (Kotlin, MediaCodec). The protocol is odp's reference receiver
  (Rust), built for Android by `android/build-native.sh`; then `./gradlew assembleDebug`.
- `appletv/`: Apple TV (to come).

Licence: Apache License 2.0.
