# Kadr

Сделайте снимок экрана, выделите важное стрелкой или запишите короткое объяснение с камерой и голосом. Файлы сохраняются на компьютере. Можно отдельно включить закрытую загрузку новых записей Kadr и Zoom на YouTube.

[**Скачать для Mac**](https://github.com/creatyvin/Kadr/releases/download/v0.15.1/Kadr-0.15.1-macOS-Universal.dmg) · [**Скачать для Windows**](https://github.com/creatyvin/Kadr/releases/download/v0.15.1/Kadr-0.15.1-Windows-x64-Setup.exe) · [Все выпуски](https://github.com/creatyvin/Kadr/releases)

| Kadr 0.15.1 | Снимок | Панель записи |
| --- | --- | --- |
| macOS 14+ · Apple Silicon и Intel | ⇧⌘9 | ⇧⌘7 |
| Windows 10/11 x64 · предварительная версия | Ctrl + Shift + 9 | Ctrl + Shift + 7 |

Сборки для тестирования. У Mac-версии нет подписи Developer ID и нотариального заверения Apple. У Windows-версии нет подписи издателя. Система может заблокировать запуск.

**[Сайт Kadr](https://kadr.creatyvin.com/)** · Начиная с 0.13.0 публичная версия проверяет обновления раз в сутки. После проверки подписи новая версия установится при выходе, когда нет незавершённых задач. В настройках можно отключить автоматику или проверить новую версию вручную. Для перехода с 0.12.0 установите обновление вручную один раз.

Для сохранения снимка или фото нажмите **⌘S** на Mac или **Ctrl+S** на Windows. Выберите имя файла и папку. Отмена возвращает в редактор с прежней разметкой. На Mac кнопка **«Сохранить…»** в плеере также открывает выбор места для видео.

Во время записи включите карандаш кнопкой или повторным нажатием сочетания записи. Удерживайте **Z** для стрелки, **A** для рамки или **Q** для свободного рисования. **Esc** возвращает управление мышью, **Delete** очищает рисунки. Подсветку кликов можно отключить кнопкой с указателем.

Для снимков и записи вход не нужен. В публичной версии 0.15.1 откройте **YouTube и Zoom → Войти через Google** и подтвердите канал. [Как подключить канал](Docs/YouTube.ru.md) · [Первые шаги](Docs/Start.ru.txt) · [Инструкция для Mac](Docs/README.ru.md) · [Кнопки редактора](Docs/Buttons.ru.md)

![Редактор снимка в Kadr на Mac](Docs/Editor.png)

## About

Kadr captures screenshots, takes photos and records camera or screen videos. The native macOS 14+ app runs on Apple Silicon and Intel and speaks English and Russian. The Windows 10/11 x64 preview has a separate implementation and a Russian interface.

[Download installers and checksums](https://github.com/creatyvin/Kadr/releases) · [Build distribution packages](Docs/Packaging.md) · [MIT license](LICENSE)

Local capture works without an account. Version 0.13.0 and plain source builds use a personal Desktop OAuth registration with YouTube Data API v3 enabled. The 0.15.1 public distribution supports an embedded desktop registration for browser sign-in. Keep JSON files, login codes, tokens and recordings out of issues and pull requests.

## Build and run on Apple Silicon

Use an Apple Silicon Mac with a Swift 6 toolchain and a recent macOS SDK. The build uses Apple frameworks and command line tools. Building and local capture require no external packages, backend or API keys.

```sh
./Scripts/build.sh
./Scripts/test.sh
open dist/Kadr.app
```

You can copy Kadr.app into your Applications folder before opening it. The script also produces dist/Kadr-arm64.zip. The build has a local ad hoc signature. It has no Developer ID signature or Apple notarization. Build from source for local use.

1. Choose **Try a sample** to practice without capturing any screen content.
2. Start a real screenshot with **⇧⌘9** or the viewfinder icon in the menu bar. If another app already owns that shortcut, Kadr tries **⌥⇧⌘9**. The menu shows the active shortcut. Click the shortcut in Settings to record a different one.
3. Allow Kadr in **System Settings → Privacy & Security → Screen & System Audio Recording** when prompted. Reopen Kadr if macOS asks. Rebuilding the app may require reauthorizing it.
4. Drag across a region of one display. The nine controls appear in a single row below the selection. The badge shows the output size in pixels.

## Permissions and login

Press the screenshot shortcut over any open Kadr panel or editor to capture it. After copying, saving or canceling the new shot, the original editor resumes with its selection. The movie filter still excludes Kadr controls.

Open **Settings** from the gear in the editor, gallery, camera or player, or from the menu bar to see screen, camera and microphone access. Request each permission independently or open the corresponding macOS settings. Refresh after changing a permission. If the screen switch is on but access remains unconfirmed, restart Kadr. To ask again, reset one permission or select **Reset all permissions…**. After confirmation Kadr runs the macOS privacy reset for its own bundle identifier and reopens Settings. This keeps local files, preferences and other apps’ permissions intact.

Enable **Launch Kadr at login** to register the installed application with macOS. Kadr starts in the menu bar without starting capture.

## Local video

Press **⇧⌘7** for a draggable camera circle at the bottom right of the display under the pointer. Toggle the microphone and press **Record** to record that entire display with the camera. Close the preview with the × button or switch to **⇧⌘8** before starting. The menu also offers Camera video and Screen + camera.

Use the top-left camera button before or during a recording to switch to screen only and back. When the camera is off, drag the compact controls by the **Screen only** label. This keeps microphone audio running if enabled. Use the gear to select a camera or move the recording to a different display. Select a microphone and choose cursor visibility before recording.

![Quick recording controls](Docs/QuickBubble.png)

**Live annotations.** Use the pointer button during screen recording to toggle the yellow click ring. Click the pencil or repeat the recording shortcut (Mac **⇧⌘7**, Windows **Ctrl+Shift+7**) to draw. Choose a tool and drag, or hold **Z** for an arrow, **A** for a rectangle or **Q** for a pen while moving the pointer. Tap **Shift** to change color. Undo with **⌘Z** or **Ctrl+Z** and add **Shift** to redo. **Esc** returns control to the underlying app and keeps the marks visible. Open drawing mode again and press **Delete** to clear them from subsequent frames. The toolbar stays out of the video. Only the recorded display receives marks. Windows requires Windows 10 version 2004 or later for live annotations.

Use **⇧⌘8** to switch modes in the camera window. Choose a camera and a microphone in the top bar. Selecting a microphone enables voice recording after macOS authorization. Kadr remembers both devices and the mute setting for **⇧⌘7**. If the selected microphone disconnects, choose another or mute before recording. A missing camera falls back to an available one on the next launch. Recording starts only when you click **Start recording**. Microphone audio is opt-in. System audio is excluded.

![Screen recording setup](Docs/ScreenVideo.png)

Screen mode records the entire display containing the preview window, including notifications and, by default, the cursor. Drag the camera circle within the display or onto another one. Moving the circle to a different display changes the recording source even during capture. Pointer movement alone leaves the source unchanged. The MP4 keeps its initial frame size and may add bars when aspect ratios differ. The floating panel can join compatible full-screen Spaces. The app excludes its own windows from ScreenCaptureKit and composites the circular video directly into output frames. Both modes support pause, resume, stop, discard and local save. Camera preview stays on during pause. Stopping releases the capture devices and loads the temporary MP4 into the same window for review. Move the pointer over the video for AVKit playback, seeking and volume controls. Playback starts on demand. Saving exports an H.264 MP4 with optional AAC audio, up to 30 fps and 1920 pixels on the long edge. Temporary recordings stay on the Mac until saved or discarded. Saved movies are listed in Gallery.

## Optional YouTube uploads

In builds with an embedded registration, open **Settings → YouTube & Zoom → Sign in with Google**. You can enter the expected @handle or channel ID to guard against a wrong destination. Accept the terms and select your Google account in the browser. Minimize Settings with ⌘M if needed. Return to Kadr, check the avatar, handle, subscriber count and ID, then confirm the channel. Repeat to add another channel. Each macOS user has their own Keychain. No Google account credentials are shipped with the application. For long meetings, [verify the channel](https://www.youtube.com/verify).

Kadr only offers channels that Google returns for the current authorization. With multiple results, select a channel and let Kadr verify that the saved credential identifies that channel alone. If Google skips channel selection or returns an ambiguous authorization, check your [default channel](https://support.google.com/youtube/answer/6019090) and sign in again with a channel owner account. [Delegated Studio permissions](https://support.google.com/youtube/answer/9481328) alone do not enable API uploads. Changing the active channel in a browser does not redirect an existing Kadr or Zoom rule. The refresh button updates channel details without connecting another channel.

For a team build the maintainer supplies a dedicated Google OAuth **Desktop app** registration with an External audience and [YouTube Data API v3](https://console.cloud.google.com/apis/library/youtube.googleapis.com) enabled. Set `KADR_GOOGLE_DESKTOP` to its downloaded JSON path outside the repository and `KADR_GOOGLE_PROJECT` to its exact project ID (prefix `kadr-`) when running `./Scripts/build.sh`. Installed-app client credentials are extractable. Use only a desktop registration, never a web client or personal tokens. The browser flow uses PKCE and a loopback redirect. Review [Google’s verification requirements](https://developers.google.com/identity/protocols/oauth2/production-readiness/sensitive-scope-verification) before wider distribution.

A plain source build allows **Add channel → Advanced** with a [Personal Desktop app client](https://console.cloud.google.com/auth/overview/personal) and YouTube Data API v3 enabled in that same project. Existing personal connections keep their own registration across updates.

Choose **Test…** beside a connected channel to preview the built-in silent 3-second clip. Confirm a private upload to test that channel without changing the automation rules. The info button on a finished upload asks YouTube for the current video status and visibility.

Select **YouTube…** after recording, use the Gallery menu or choose an existing MP4. Manual uploads start with Private visibility. Each source has a separate channel and opt-in automation. Automatic Kadr uploads save the original and skip review after a normal stop. Interrupted movies still open for review. Choose the local Zoom recording folder to detect new, playable Zoom MP4s and either review or auto-upload them. Kadr does not control Zoom or start meetings. Only share meetings you have permission to upload.

Kadr sends video directly to YouTube. When YouTube returns a video ID, Kadr copies the link and retains it in the queue. Processing may take longer. A private link does not grant viewing permission. The API client and refresh tokens are stored in macOS Keychain. Queue metadata and resumable session URLs are in the user's Application Support directory. Keep both the JSON and queue private. Disconnect locally in Kadr and [revoke access in Google](https://myaccount.google.com/connections) to remove a grant. Originals and uploaded videos remain. [YouTube Terms](https://www.youtube.com/t/terms) · [Google privacy policy](https://policies.google.com/privacy)

## MacBook camera

Press **⇧⌘8** to open a compact camera window centered on the display under the pointer. Allow access on first use. The window stays above other ordinary windows. Photo capture starts only when you click the shutter or press Return. Pick the original photo resolution or half size, take the shot immediately, stop the timer to switch to manual mode, or press Esc to cancel. Settings offers instant capture or a 3, 5 or 10 second delay after pressing the shutter.

Kadr turns off the camera after capture and opens the entire photo in the annotation editor. Use **Space** to copy, **⌘S** to save, **⇧⌘8** to retake or **Esc** to discard. Taking a photo requires camera access only. The photo stays in memory until you choose an output action or dismiss the editor.

The main photo controls sit below the image. Choose **Select area**, use your Kadr screenshot shortcut, or drag directly across the photo with the pointer tool. The same toolbar stays under the photo. Copy and save use the selected source pixels. Choose **Full photo** or press **⌘A** to restore the frame with annotations intact.

![Selecting part of a sample photo](Docs/PhotoCrop.png)

## Controls

| Button | Gesture |
| --- | --- |
| Arrow | Hold Z, move the pointer from tail to tip, then release |
| Rectangle | Hold A, move the pointer and release |
| Pencil | Hold Q and move the pointer to draw a freehand stroke in the current color |
| Color square | Click or tap either Shift key to cycle red → lime → cyan → yellow |
| Undo | ⌘Z |
| Redo | ⇧⌘Z |
| Choose a file name and folder, then save | ⌘S |
| Copy and close | Space or ⌘C |

Click a drawing tool to keep it active for several marks. Click it again to return to moving the selection. Hold Shift while drawing to constrain a square or snap an arrow to a 45° increment. Only a separate Shift tap changes color. Each new capture starts in red. Physical A, Z and Q work with Cyrillic layouts. Esc discards the capture and ⌘A selects the whole display or photo.

Settings include independent screen and camera shortcuts, camera timer, launch at login, language, separate image and video folders, file format (PNG, JPEG or BMP) and 1× Retina scaling.

**Save…** opens the macOS file dialog for screenshots, photos and recordings. Kadr suggests a name and starts in the configured folder (initially Desktop for images and ~/Movies/Ролики for video). Choosing a different location for one file leaves these settings unchanged. Canceling the dialog keeps the selection and annotations or returns to the recorded video. A successful local video save also copies the MP4 file for pasting with ⌘V. On Windows, **Ctrl+S** opens the save dialog for the current PNG.

## Filenames

Names start with local capture time (yyyy-MM-dd HH.mm.ss) and the foreground application. During video capture, Kadr samples the foreground app about once per second, excludes pauses and uses the app with the longest active duration. For Chrome, a visible window title may also appear in the filename if available from macOS. Kadr keeps the timing totals in memory only for the current recording. Review titles before sharing files.

## Privacy and storage

ScreenCaptureKit takes a still of the display under the pointer, including during video recording. The screenshot may include a visible camera preview or Kadr message. Copying, saving or canceling the screenshot leaves recording and pause state unchanged. Only the selected area and its annotations go into the output. Copy writes PNG and TIFF to the system pasteboard. Editing and saving work locally. Gallery keeps up to 20 recent entries, skips clipboard-only shots and leaves files intact when cleared.

## Verification

Run the tests in a logged-in macOS desktop session. They use a generated landscape, an isolated pasteboard and temporary files. They cover crop geometry, tool layout, input events, annotations, image encoding, Shift color cycling, keyboard routing and window cleanup. Camera tests inject synthetic frames and check timing, permissions, device changes, window positioning, cancellation and resolution. Video tests encode and decode synthetic MP4s, including microphone-style PCM samples, signal levels on both sides of a pause and moving the camera overlay. Synthetic display layouts exercise rapid monitor changes, failed switches and cursor targeting. Tests do not use a physical camera, capture the desktop or send files. An interactive checklist is in [Docs/Testing.md](Docs/Testing.md).

[MIT license](LICENSE)

## Local development signature

If you use an Apple Development identity for local testing, sign a separate install copy with the same identity after rebuilding. Leave the distributable archive separate. For a Mac with one Apple Development identity, run these commands from the project directory after building.

~~~sh
mkdir -p .build/local-install
ditto --norsrc --noextattr dist/Kadr.app .build/local-install/Kadr.app
codesign --force --sign "Apple Development" --timestamp=none --options runtime --entitlements Resources/Kadr.entitlements .build/local-install/Kadr.app
codesign --verify --strict .build/local-install/Kadr.app
~~~

Install that copy in a consistent location after quitting Kadr and saving any pending recording. To inspect the installed app's permission status without capturing any media, run the following command. The screen preflight result is advisory. Kadr uses ScreenCaptureKit when a capture is requested.

~~~sh
open -n -g -W --stdout "$PWD/.build/access.txt" "$HOME/Applications/Kadr.app" --args --check-access
cat .build/access.txt
~~~
