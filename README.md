# PPP PS2 Legacy

Unofficial native Windows PS2 emulator derivative of [PCSX2 1.6.0](https://github.com/PCSX2/pcsx2/tree/v1.6.0), compiled from upstream source with a custom window title. It is not a launcher. Original GPL and other license notices apply. No BIOS or games are included.

## Target: 0.2.5

- Intel Pentium E5400 (2 cores, 2.7 GHz), SSE2/SSSE3, no SSE4.1 or AVX.
- Windows 11 x64, running a Win32 executable; Radeon RX 580 and 8 GB RAM.
- GSdx SSE2, Direct3D 11 and OpenGL rendering; LilyPad for gamepads.
- A single Release Win32 build avoids modern Qt dependencies and additional AVX2/SSE4 configurations.

Download the ZIP from [GitHub Actions](https://github.com/Jfdedit3/ppp/actions) after a successful build, extract it, and launch PPP-PS2.exe. The build remains unverified on target hardware until tested. USB DualSense automatic mapping is integrated in LilyPad: plug the controller in before starting the emulator, keep DirectInput enabled and Port 1 set to DualShock 2. Existing DualSense bindings are preserved. The layout maps both sticks, D-pad, face buttons, shoulders, digital triggers, Create/Options and stick clicks. Physical hardware validation is pending; Bluetooth, adaptive triggers and vibration are not guaranteed. A fully customized UI remains planned. Some games may run slowly due to CPU limitations.

## Low-end performance profiles

After initial portable setup, close PPP and run `PPP-Performance.cmd` from the extracted folder. Option 1 selects native-resolution D3D11 hardware, option 2 OpenGL hardware, option 3 D3D11 software, option 4 restores the initial configuration backup. The profile disables MTVU on the two-core target and enables the performance overlay. EE underclocking is optional and may reduce actual game FPS. These settings are global and do not modify controller bindings or memory cards.

Call of Duty 2: Big Red One has a known hardware texture decompression bug in PCSX2 1.6.0; the upstream hybrid renderer fix (https://github.com/PCSX2/pcsx2/pull/6401) is not backported. Hardware mode may still show corruption; software mode is slow on the E5400. No measured FPS improvement or game compatibility guarantee is claimed.

## Diagnostic ZIP

Start the game in windowed mode, reproduce the slow scene, then double-click `PPP-Diagnostics.cmd` in the portable folder and return to gameplay. The script samples CPU, threads, RAM, Windows GPU engine counters when available and FPS/EE/GS window titles for 20 seconds, then exports a ZIP with selected settings and emuLog.txt. PPP 0.2.5 also logs native performance metrics every five seconds when running. The tool does not upload data; review local paths in the log before sharing. Missing counters are reported as unavailable. Windows runtime testing is pending.

## Big Red One PAL renderer workaround (0.2.5)

For disc CRC DFB26142 (SLES-53415), automatic FMV-triggered renderer changes are suppressed to prevent a persistent slow software mode. F9 remains available. This is a speed-oriented workaround, not a backport of the texture-decompression fix: hardware rendering may display corrupted textures or FMVs. The log records `PPP FMV` when an automatic switch is skipped. Compare the same gameplay scene using the diagnostic ZIP.

## Experimental hybrid textures (0.2.5)

For Big Red One PAL CRC DFB26142 only, qualifying small opaque textured sprites with no active depth buffer are processed synchronously by the legacy SSE2 software rasterizer. All other drawing stays on the configured hardware renderer. The texture cache is invalidated after each hybrid draw. Inspired by PCSX2 PR #6401, using the existing 1.6.0 scanline implementation rather than transplanting the modern engine. Set `PPP_HybridTextures=0` in GSdx.ini while PPP is closed to disable the experimental path; F9 remains available. Compilation and physical gameplay validation are required. No claim is made that every texture or scene is fixed.
