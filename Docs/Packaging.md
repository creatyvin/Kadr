# Distribution builds

The scripts run on an Apple Silicon Mac with Swift 6, the macOS SDK, Python 3.12 and Node 24. Each user signs in separately. Never add a user grant, Keychain export, personal client or development profile to an installer.

## Public releases

Start in a clean checkout. Run the following commands in one shell before the packaging and checking commands below. This builds the icon assets, excludes the team registration and puts both installers in `dist/public/`.

```sh
unset KADR_GOOGLE_DESKTOP KADR_GOOGLE_PROJECT
export KADR_PUBLIC=1
export KADR_PUBLIC_OAUTH="$HOME/Library/Application Support/Kadr Releases/kadr-public-desktop.json"
./Scripts/build.sh
```

Keep both settings through packaging and verification. Only the maintainer supplies the Desktop app export for `kadr-public`. The two installers use the same registration for browser sign-in. A desktop registration can be extracted from the installer. Never supply a server secret or a user grant. Keep the export outside the repository. The public scripts copy just the project and client registration fields into `KadrPublicOAuth.json` and reject the team registration. The legacy `GoogleDesktop.json` marker must stay absent for signed updates from 0.13.0.

For an independent build that prompts for a personal client, unset `KADR_PUBLIC_OAUTH` and use clean staging directories. Check the installed sign-in flow and the reviewer demo before releasing a new public client.

## Private team builds

For a separate internal build, unset KADR_PUBLIC. Start with a clean build directory and an empty destination for this version. Use a team build in dist/Kadr.app or build it with Scripts/build.sh and the environment variables KADR_GOOGLE_DESKTOP (path outside the source tree) and KADR_GOOGLE_PROJECT (kadr-desktop). This edition bundles the desktop registration in both packages. Keep it off public release pages.

## macOS universal DMG

Install dmgbuild 2.0.0 and Pillow into .build/share/tools/venv or set DMGBUILD to a compatible dmgbuild executable. The macOS check requires Rosetta for the Intel test on Apple Silicon.

```sh
./Scripts/test.sh
./Scripts/package-mac.sh
./Scripts/check-dmg.sh
```

The DMG holds the app and an Applications shortcut. The check mounts it read-only, verifies both code signatures and compares the OAuth registration and the bundled test video. It runs the diagnostic mode under arm64 and x86_64. This macOS build has an ad hoc signature and has not been notarized.

## Windows x64 preview

The implementation in Windows uses Electron, Chromium MediaRecorder, the system browser and per-user Windows encrypted storage. The UI is Russian. The README in Docs/Start.ru.txt covers its main differences from the Mac app.

Use makensis 3.13 on PATH. Download electron-v45.8.2-win32-x64.zip from the [Electron release](https://github.com/electron/electron/releases/tag/v45.8.2) to .build/share/downloads/verified-electron-v45.8.2-win32-x64.zip. The build verifies its SHA-256 before extraction. It brands the binary with the Kadr icon, checks the exact contents of app.asar and packages the runtime with its license notices. The per-user installer writes Start menu and desktop shortcuts. Its uninstaller only removes the listed program files, shortcuts and registry entries.

```sh
npm ci --prefix Windows/Build --ignore-scripts
node --test Windows/Build/check.cjs
./Scripts/package-windows.sh
SEVEN_ZIP="$(command -v 7zz)" PYTHON="$(command -v python3)" ./Scripts/check-windows.sh
```

The packager downloads Koffi 3.5.1 from npm with install scripts disabled, checks both archive hashes and includes the x64 Node-API module and MIT notice. It reads the three mouse button states locally during screen recording when highlights are enabled. Pause, drawing mode and stop suspend polling. Use Windows 10 2004 or later for capture exclusion of the transparent preview window.

The check requires 7-Zip with NSIS support and Python with pefile. It extracts the installer to a temporary directory, compares every payload file to the build and verifies PE metadata, including the x64 application and the installer and uninstaller. With no signing tool configured, the installer is an unsigned preview. Windows may show an unknown publisher.

### Windows publisher signing

Set `KADR_WINDOWS_SIGNER` to an executable that accepts one file path and signs that file in place with a trusted Authenticode code signing certificate, SHA-256 and a trusted timestamp. Install `osslsigncode` with a trusted CA store on the build host. Keep signing credentials outside the repository. The build invokes the tool on the branded app, native module, NSIS uninstaller and final setup file. It stops on signing or verification failure. Run packaging and checks with the same environment. Generate update manifests and checksums only after signing. The Ed25519 update key is separate from the publisher certificate.

On Windows, verify the expected publisher and a Valid result from `Get-AuthenticodeSignature` on the downloaded installer before distributing it. A new signed binary can still trigger [Microsoft Defender SmartScreen](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation). Keep Defender enabled.

Before general rollout, run the preview under a standard Windows account. Check installation, desktop and tray launch, screenshot annotations, screen and camera capture, mouse clicks inside and outside the selected display, full screen drawing and clearing, Ctrl+Shift+7 and Esc, microphone, pause, playback, private test upload to an authorized channel, old Zoom file exclusion, a newly recorded Zoom meeting, restart and uninstall. Use disposable test data. Packaging tests on a Mac cannot validate Windows permissions, drivers or registry changes.

## Hand-off

```sh
./Scripts/collect-installers.sh
```

Share the folder for the specific version in dist, or just the matching installer and the quick-start file. Keep the staging area, local settings and all other dist files on the build machine.

## Publishing public updates

With `KADR_PUBLIC=1`, run both packaging and checking scripts and then `./Scripts/collect-installers.sh`. On the release Mac run `node Scripts/sign-release.mjs`. Attach the resulting `Kadr-update.json`, both installers, and SHA256SUMS.txt from that version's folder under dist/public to the same stable GitHub release. Tag it with v followed by the exact three-part version. Check public downloads before announcing it. An unsigned release cannot update existing installations.

The Ed25519 public key lives in Resources/UpdateKey.txt. The private key is in the release operator's local Application Support/Kadr Releases directory. Back it up securely off the build machine. Never upload it. The initialization switch is for a new project identity only. Existing installations reject a replacement key.

Eligible public builds check the stable GitHub release daily. A signed manifest binds the version to the size and SHA-256 of each installer. Both clients derive the package URL from the version and a fixed repository. Team builds do not follow the public feed. On macOS, install Kadr.app in a writable Applications directory. Windows uses a per-user installation. Use Settings for a manual check and restart. Version 0.12.0 predates automatic updates.
