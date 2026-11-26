# The receiver (Rust, libodp_receiver) calls back into these by name through JNI: keep them as they are.
-keep class app.omninput.screen.Odp { *; }
-keep interface app.omninput.screen.OdpListener { *; }
-keep class * implements app.omninput.screen.OdpListener { public void onEvent(java.lang.String, byte[]); }
