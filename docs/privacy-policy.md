# Privacy Policy for DartNative Go

**Effective date:** 18 December 2026  
**App:** DartNative Go  
**Android package:** `com.beatcodestudio.dngo`  
**Developer:** Beatcode Studio

This policy describes how the DartNative Go Android app handles information. DartNative Go is a development sandbox for DartNative. You install the preview app, then open projects served from your computer or from a URL you choose.

Use this page as the privacy policy URL in Google Play Console:

`https://github.com/crazidev/dartnative_go/blob/main/docs/privacy-policy.md`

## Who is responsible

Beatcode Studio publishes DartNative Go. Questions about this policy can be opened on the project issue tracker:

[https://github.com/crazidev/dartnative_go/issues](https://github.com/crazidev/dartnative_go/issues)

## Summary

DartNative Go keeps app settings and recent project links on your device. The preview app talks to a development server or preview URL that you open. Beatcode Studio does not run a DartNative Go account system, advertising network, or analytics backend for this app.

Projects you open inside the sandbox can use device features such as the camera, microphone, photos, contacts, location, and biometrics when those projects ask for them. Those projects may also send data to servers chosen by the project author.

## Information stored on the device

The app stores local preferences so it can reopen your last session. This can include:

- Recent project names and URLs
- DevTools and error-display settings
- Keep-alive and notification settings
- Whether agent remote control, screenshot sharing, and runtime log forwarding are enabled

This information stays in the app’s local storage on your device. You can clear it by clearing the app’s storage or uninstalling the app.

## Information sent to a development server or preview URL

When you connect to a project, the app downloads that project’s code bundle, assets, and fonts from the server or URL you selected. That server is usually the `dngo` CLI on your computer, or a static preview host you chose.

If you turn on the related settings, the app can also send the following to that same connected server:

- Runtime and console logs
- A screenshot of the current app window

Screenshot sharing and runtime log forwarding are off until you enable them. Agent remote control is off by default on a fresh install.

Local network discovery can look for DartNative Go development servers on your Wi-Fi. Camera access is used to scan a project QR code.

## Device permissions

DartNative Go declares the permissions that the shell and previewed projects can use. A permission stays unused until the shell or a project asks for it. Android shows a prompt before sensitive access.

| Permission or capability | Why the app may request it |
| :--- | :--- |
| Internet, network state, Wi-Fi state | Connect to a development server, preview URL, or project network request |
| Camera | Scan a project QR code, and let a previewed project take photos or video |
| Microphone | Let a previewed project record audio or video sound |
| Photos and media | Let a previewed project pick or save photos and videos |
| Contacts | Let a previewed project read contacts |
| Location, including background location | Let a previewed project use location while open or in the background |
| Biometrics | Let a previewed project use fingerprint or face unlock |
| Notifications | Show notifications from the shell or a previewed project |
| Foreground service, wake lock, battery optimization | Keep a preview session running when you ask the app to stay active |

## Projects you open

DartNative Go runs guest projects. A project can use the capabilities above and can send data to services chosen by that project, such as sign-in, Firebase, or another backend. Beatcode Studio does not control those project servers.

Open only projects and URLs you trust. The privacy practices of a guest project are the responsibility of that project’s author.

## DartNative license check

Release builds include a DartNative license key. The DartNative runtime may contact DartNative license servers to confirm that license. That check is part of running the DartNative framework. It is separate from the projects you preview.

## Google Play

If you install DartNative Go from Google Play, Google processes install, device, and crash information under [Google’s privacy policy](https://policies.google.com/privacy). Beatcode Studio receives the Play Console reports Google provides to app developers, such as crash and install statistics.

## What we do not do

Beatcode Studio does not sell personal information from DartNative Go. The app does not show ads and does not require a Beatcode Studio account.

## Children

DartNative Go is a developer tool. It is not directed at children under 13, and we do not knowingly collect personal information from children.

## Retention and deletion

Local app data remains on the device until you clear storage or uninstall the app. Data sent to a development server or preview URL is retained by that server’s operator, usually you or the person who shared the project. GitHub issue reports are retained according to GitHub’s practices.

## Changes

If this policy changes, the updated text will be published in this file and the effective date will change.

## Contact

Beatcode Studio  
DartNative Go  
[https://github.com/crazidev/dartnative_go/issues](https://github.com/crazidev/dartnative_go/issues)
