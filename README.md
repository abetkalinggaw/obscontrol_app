# MULMEDMUMED

MULMEDMUMED turns your Android phone into a remote control for OBS Studio. Preview the next scene, switch what viewers see, adjust microphones, and check your stream while you’re away from the computer.

[![Download APK for Android](https://img.shields.io/badge/Download_APK-1C2126?style=for-the-badge&logo=android&logoColor=FF5C00)](https://github.com/abetkalinggaw/obscontrol_app/releases/latest/download/app-release.apk)

[View all releases](https://github.com/abetkalinggaw/obscontrol_app/releases)

![Landscape monitor showing Coast in Preview, Opening on Program, and eight scene buttons](screenshots/monitor.png)

In this sample session, **Opening** is on air and **Coast** is ready in Preview. Tap **Fade** to blend into Coast or **Cut** to switch instantly.

## Connect to OBS Studio

1. Connect your phone and the computer running OBS to the same local network.
2. In OBS, open **Tools → WebSocket Server Settings**. Enable the server and authentication, then select **Show Connect Info**.
3. On your phone, tap **Home → Connect to OBS**. In **Quick Connect**, select **OBS Studio** and **Local**.
4. Tap **Scan OBS QR code** and point the camera at the code on your computer. Select **Save as default profile** if you use this studio regularly. Tap **Use details**, then **Connect**.

Keep the QR code private because it contains your connection details. If you can’t scan it, enter the address, port, and password shown in OBS. You can also use **Scan LAN** to find the computer.

<p align="center">
  <img src="screenshots/quick-connect.png" width="35%" alt="Quick Connect with the OBS QR scanner, manual entry, and Scan LAN">
  <img src="screenshots/home.png" width="35%" alt="Home showing the connected studio, stream and recording timers, and current Program scene">
</p>

Once connected, **Home → At a glance** shows the studio name, current scene, and stream and recording status. Tap **Open Live** to reach the scene switcher.

**Away from your local network?** If you already have a Quick Tunnel, choose **Cloudflare → Quick Tunnel (free)** in Quick Connect. Paste the current URL, enter your OBS password, and tap **Connect**. Update the URL whenever the tunnel restarts.

For Streamlabs or vMix, open **Settings → Connection guide** and choose your broadcasting app. Available controls vary by app.

## Switch scenes

Check the Studio toggle before tapping a scene.

| Mode | What happens when you tap a scene |
| --- | --- |
| **Studio on** | The scene appears in **Preview** on the left. **Program** on the right stays on air until you tap **Cut** or **Fade**. |
| **Studio off** | The scene goes straight to **Program**. Viewers see the change immediately. |

- **Arrange scenes** by holding a tile and dragging it to a new position. Swipe to see more scenes.
- **Go fullscreen** with the monitor icon. You can still switch scenes. Tap **Exit** to rearrange them.
- **Fade to black** switches Program to an empty scene named **Black**. If it’s missing, the app asks before creating it and fading to it. The stream continues.

## Run a broadcast

| Live | Audio mixer | Diagnostics |
| --- | --- | --- |
| ![Live with side-by-side Preview and Program above the scene switcher](screenshots/live.png) | ![Audio mixer showing two microphones, background music, and muted video playback](screenshots/audio.png) | ![Diagnostics showing OBS upload traffic, dropped frames, and performance](screenshots/diagnostics.png) |

- **Live → Broadcast** lets you start or stop streaming and recording independently. Confirm **End stream** or **Stop recording** when you’re finished.
- **Audio** shows each source’s levels. Drag its slider to adjust volume or tap the speaker to mute or unmute it. Open **Mixer options → Channel visibility** to hide channels. With a saved profile, you can also pin favorites to the top.
- **Home → View diagnostics** shows dropped frames, CPU usage, and upload traffic for the OBS stream alone, measured in MB/s. A dash means there’s no reading yet.

To leave OBS running, tap **Disconnect** on the **At a glance** card. Any active stream or recording continues on the computer.
