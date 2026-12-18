# Gotify Desktop for macOS

A native SwiftUI and AppKit menu-bar client for [Gotify](https://gotify.net/). Browse messages from the menu bar, receive macOS notifications, and keep a recent inbox available offline.

![Gotify inbox in light appearance with sample messages](docs/screenshots/inbox-light.png)

![Gotify inbox in dark appearance with sample messages](docs/screenshots/inbox-dark.png)

Screenshots show a disposable local server and sample messages. The app also supports Dracula and Alucard appearances.

## Features

- Menu-bar Quick View and a searchable main inbox with application filters and message counts.
- Live messages, native notifications, priority filtering, quiet hours, pause controls, and per-application notification rules.
- Optional unread indicators, Markdown, supported links and images, and previews for public web links.
- A bounded offline cache, reconnect handling, and connection diagnostics.
- System, Light, Dark, Dracula, and Alucard appearances. System follows macOS automatically.
- A client token stored in macOS Keychain, with HTTP and HTTPS support including local servers and path prefixes.

## Download

Open **Releases** on this repository's GitHub page and download the macOS arm64 DMG from the latest release. Open it and drag Gotify Desktop onto Applications. The app is ad-hoc signed, so follow the [downloaded build instructions](#opening-a-downloaded-build) if macOS blocks it.

Releases are not copied automatically when you fork a repository. See [publishing releases from a fork](#publishing-releases-from-a-fork) to make downloads available on your fork.

## Build and run

You need an Apple silicon Mac running macOS 14 or later, with Xcode and a Swift 5.9 or newer toolchain.

```sh
scripts/build-app.sh release
open '.build/Gotify Desktop.app'
```

Use `scripts/build-app.sh debug` for a debug build. You can also double-click [Launch Gotify.command](Launch%20Gotify.command) in Finder. It builds the app if the bundle is missing. The script creates an ad-hoc-signed development bundle in `.build`, separate from the older Tauri application and its data.

Open Settings from the main window and enter your server's HTTP or HTTPS URL and a Gotify **client** token. Include any path prefix in the URL. Test Connection validates the values without saving them. Save and Connect stores the credential in Keychain. Leaving the token blank retains the saved token for the same server URL.

After setup, the app starts in the menu bar by default. Left-click the Gotify gopher for Quick View. Right-click it for pause controls, Show Main Window, and Quit. Closing the main window hides it. Settings is always available in the main toolbar and with ⌘,. Connection diagnostics are in Settings → Server → Diagnostics.

## Opening a downloaded build

Builds created on your own Mac usually open without the download warning. GitHub Actions artifacts are ad-hoc signed and have not been notarized by Apple, so macOS may block a downloaded copy.

1. Download the DMG from a GitHub Release and open it. Drag **Gotify Desktop.app** onto the Applications shortcut, then eject the disk image. GitHub Actions artifacts are ZIP files that contain the DMG. If you already have an app named Gotify Desktop in Applications, Finder may ask to replace it. Check which app you want to keep before replacing it.
2. Try opening the app. If macOS blocks it, open **System Settings → Privacy & Security**, scroll to the security section, and choose **Open Anyway**. Confirm when macOS asks. On macOS versions that support it, you can also Control-click the app in Finder and choose **Open**.
3. If macOS still reports that the app is damaged, and you trust the source of the download, remove its quarantine attribute in Terminal and open it again.

   ```sh
   xattr -dr com.apple.quarantine "/Applications/Gotify Desktop.app"
   ```

   Adjust the path if you installed the app somewhere else. Removing quarantine bypasses this download check for that copy, so only do this for a build you trust. A newly downloaded build may need the same steps again.

## Notifications and inbox

Gotify requests macOS notification permission when the stream first connects. Settings shows the permission status and delivery errors. Allow notifications in System Settings and check Focus if banners are missing. Pause and quiet hours suppress notifications while message receipt and caching continue.

Search matches cached titles, bodies, and application names. Enable unread indicators in Settings → General to track new live messages. Click a message to mark it read, use the circle to toggle its state, or use the checkmark to mark all matching messages read. Turning indicators off clears unread marks. Settings → Application notifications lets each app inherit the global priority, use its own minimum, or mute alerts. Changing credentials resets these rules and unread marks.

The cache holds the configured number of recent messages, with an additional 16 MiB limit on message text. The app also keeps application metadata and a bounded icon cache for offline display. These files are stored in a private Application Support directory. Gotify application-token fields are not stored.

Link previews are enabled by default and requested only for visible messages. They contact the linked website and permit public IPv4 destinations on ports 80 and 443. IPv6-only, private, loopback, and other restricted addresses are skipped. Redirects are checked and resolved independently, connections are pinned to approved addresses, and response sizes and times are limited. These restrictions do not apply to the configured Gotify server. Both inboxes display up to four Markdown images per message with previews enabled, using the same checks and a 2 MiB limit per image. HTTP server connections do not encrypt traffic.

## Sample server and screenshots

With Docker running, launch an isolated Gotify 2.9.0 server and a separate copy of the app with sample messages.

```sh
python3 scripts/demo.py
```

Enter the temporary server URL and client token printed by the script in the demo app's Settings. Quit the demo app or press Ctrl-C in the terminal to stop the server and remove its temporary app data and Keychain item. The demo uses a unique bundle identifier and does not change your normal app settings. Screenshot capture requires macOS screen recording permission for the capture tool you choose.

## Tests and CI

```sh
swift test
scripts/test-live-server.sh
```

The live-server test needs Docker and Node.js. It creates a disposable Gotify 2.9.0 server and checks authentication, path-prefix routing, pagination, streaming, and deletion. Two optional tests can be run with `GOTIFY_TEST_KEYCHAIN=1` and `GOTIFY_TEST_PUBLIC_PREVIEW=1` respectively.

GitHub Actions runs the unit tests, builds the release app on an Apple silicon runner, verifies the ad-hoc signature, and uploads a disk image as a build artifact. The Docker-backed live-server test is run locally and is not part of that workflow. See [stress results](docs/stress-results.md) for the recorded workload and limits of the leak check. To repeat the stress run, build a release bundle and run `python3 scripts/stress.py` with Docker and Xcode command line tools available.

## Publishing releases from a fork

Enable GitHub Actions on your fork. To release, raise `CFBundleShortVersionString` in `Resources/Info.plist` and merge that change into `main`. The release workflow publishes the new version as tag `vMAJOR.MINOR.PATCH` on that commit, and skips versions that already have a release. You can also release any commit by pushing a version tag yourself:

```sh
git tag v0.1.0
git push origin v0.1.0
```

The release workflow tests and builds the Apple silicon app, then creates a GitHub Release on the repository where the version was pushed. It includes the drag-to-Applications DMG and a SHA-256 checksum. It uses GitHub's built-in token and requests `contents: write`; organization policies may restrict that permission. GitHub does not copy releases into forks, and Actions may need to be enabled explicitly for a fork. These builds are ad-hoc signed and are not notarized.

## Signing and limitations

The development bundle and CI artifact use ad-hoc signing. Distributing outside the Mac App Store requires a Developer ID signature, hardened-runtime configuration, and Apple notarization. App Store distribution has separate signing, sandboxing, and review requirements. Launch at login depends on macOS accepting the app bundle as a login item, so use a properly installed, signed bundle for distribution.

The app reuses a loaded credential during a session and skips unchanged Keychain writes. An ad-hoc signature can change on rebuild and trigger another Keychain prompt. To use a consistent signing identity, set `GOTIFY_SIGNING_IDENTITY` to the name or hash of an installed Apple Development identity when running the build script. The first identity change may still require authorization.

Native notification presentation and launch-at-login behavior depend on macOS permissions and signing. Automated tests cover notification policy and Keychain operations. End-to-end notification click navigation and login-item registration still need validation on a properly signed installation. macOS controls the notification's application badge. An application icon is attached to notifications when available.

The client rejects redirects for authenticated Gotify requests and icon requests to avoid forwarding credentials. Configure the final server URL directly. The app supports one server and client token at a time and does not migrate the old application's settings or cache. Dracula and Alucard use the [official Classic palettes](https://draculatheme.com/spec).
