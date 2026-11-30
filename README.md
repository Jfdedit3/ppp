# PPP PS2 Legacy

Unofficial native Windows PS2 emulator derivative of [PCSX2 1.6.0](https://github.com/PCSX2/pcsx2/tree/v1.6.0), compiled from upstream source with a custom window title. It is not a launcher. Original GPL and other license notices apply. No BIOS or games are included.

## Target: 0.2.1

- Intel Pentium E5400 (2 cores, 2.7 GHz), SSE2/SSSE3, no SSE4.1 or AVX.
- Windows 11 x64, running a Win32 executable; Radeon RX 580 and 8 GB RAM.
- GSdx SSE2, Direct3D 11 and OpenGL rendering; LilyPad for gamepads.
- A single Release Win32 build avoids modern Qt dependencies and additional AVX2/SSE4 configurations.

Download the ZIP from [GitHub Actions](https://github.com/Jfdedit3/ppp/actions) after a successful build, extract it, and launch PPP-PS2.exe. The build remains unverified on target hardware until tested. USB DualSense automatic mapping is integrated in LilyPad: plug the controller in before starting the emulator, keep DirectInput enabled and Port 1 set to DualShock 2. Existing DualSense bindings are preserved. The layout maps both sticks, D-pad, face buttons, shoulders, digital triggers, Create/Options and stick clicks. Physical hardware validation is pending; Bluetooth, adaptive triggers and vibration are not guaranteed. A fully customized UI remains planned. Some games may run slowly due to CPU limitations.
