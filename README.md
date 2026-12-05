<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Blue Bloom icon">
</p>

<h1 align="center">Blue Bloom with LHDC</h1>

<p align="center">High-quality Bluetooth audio for your Mac</p>

<p align="center"><b>English</b> · <a href="README.zh-Hans.md">简体中文</a></p>

Blue Bloom is a menu bar app that streams your Mac's audio to Bluetooth headphones using **LHDC-V, LHDC V2–V4, LLAC, LDAC, aptX HD, aptX, AAC or SBC**. The codec choices depend on the active mode on your headphones.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.png">
    <img src="docs/images/panel-light.png" width="348" alt="The Blue Bloom menu bar panel streaming LDAC at 96 kHz / 24-bit">
  </picture>
</p>

## Features

- **LHDC audio** includes LHDC V5 up to 192 kHz / 24-bit, LHDC V2–V4 and LLAC. LHDC V5 defaults to adaptive bitrate and offers fixed intermediate targets of 525, 550, 600, 700, 750, 800, 825 and 850 kbps. Available rates and bitrates depend on the headphones and the Bluetooth link.
- **Other codecs** include LDAC up to 96 kHz / 24-bit (330, 660 or 990 kbps), aptX HD (24-bit), aptX, AAC up to 320 kbps, and SBC including SBC XQ (dual channel, about 500 kbps).
- **Adaptive bitrate** steps down during Bluetooth congestion and raises the bitrate once the link clears. It is available for LHDC V5, LDAC, SBC and AAC.
- **Wi-Fi coexistence**: detects 2.4 GHz Wi-Fi and adapts packet size and bitrate recovery automatically, plus an optional **Pause AirDrop and AirPlay while streaming** toggle in **Settings › Advanced › Wi-Fi Interference** to prevent AWDL dropouts on Macs with shared Wi-Fi and Bluetooth radios.
- **Sample rate that follows your music**: while Apple Music plays, Blue Bloom aims for the track's sample rate (within what the codec supports); otherwise it follows the output device. When a player sets the device to a rate the codec doesn't take (Roon in exclusive mode playing a 96 kHz album into aptX headphones, say), Blue Bloom converts it to the nearest rate the codec does take.
- **Volume and buttons**: the Mac volume drives the headphones' own amplifier (AVRCP absolute volume), and the headphones' play, pause and skip buttons control the Mac.
- **Battery level** of the headphones in the menu.
- **Automatic mode** takes over when the headphones support a high-quality codec such as LHDC, LLAC, LDAC or aptX.
- **Update checks**: optionally checks GitHub Releases once a day (can be turned off in **Settings › General**, or triggered manually from **Settings › About**).
- Available in English, Simplified Chinese, Traditional Chinese, Japanese, Korean, German, French and Spanish.

## Requirements

- The release app requires an Apple silicon Mac running macOS 14.2 or later.
- LHDC V5 streaming was tested on macOS 27.2.1 with Moondrop Golden Ages 2. LHDC V2–V4 and LLAC were verified with offline encoder tests. Blue Bloom asks before it takes over headphones on macOS versions outside its tested list.

## How it works

- Blue Bloom talks to the macOS Bluetooth daemon directly and opens the A2DP channels to your headphones itself, so it can choose the codec and bitrate. It also holds the hands-free and remote control channels, so macOS doesn't switch the headphones to call mode and the volume and buttons go through Blue Bloom.
- It adds a virtual audio device named **Blue Bloom**, which is there while Blue Bloom runs. Audio that apps play to it is encoded and streamed to the headphones.
- When you quit Blue Bloom or turn it off, the headphones go back to macOS. If the music was playing through Blue Bloom, it is paused first and the sound output goes back to the previous device.

## Limitations

- While Blue Bloom is connected, other apps can't use the headphones' microphone, including calls, dictation and recording.
- macOS uses the same Bluetooth radio to scan for nearby devices (for about 15 seconds when you come back to the Mac after a pause, and when the Sound menu or Control Center opens), and Macs with shared Wi-Fi and Bluetooth radios can also pause Bluetooth briefly during AWDL discovery (AirDrop/AirPlay). At a fixed bitrate, especially the highest one, the sound can drop out then; Adaptive steps down while a scan lasts, and enabling **Settings › Advanced › Pause AirDrop and AirPlay while streaming** prevents AWDL bursts while audio is playing.
- Blue Bloom relies on private macOS interfaces, so a macOS update can break it. If that happens, turn Blue Bloom off or quit it.

## Install

### Download

1. Download the Apple silicon archive, extract it, and move `BlueBloom.app` to Applications. [Download from GitHub Releases](https://github.com/Ryan83602/bluebloom-lhdc/releases/latest)
2. Open Blue Bloom. The app uses an ad-hoc signature. If macOS blocks the first launch, use **Open Anyway** in **System Settings › Privacy & Security**.
3. Allow Bluetooth access, read the first-run notice, and install the Blue Bloom audio device when asked. This needs an administrator password once.

macOS may ask for Bluetooth access again after an update.

### Build from source

You need Xcode 26 or later and [Bazelisk](https://github.com/bazelbuild/bazelisk) (`brew install bazelisk`).

```sh
git clone https://github.com/Ryan83602/bluebloom-lhdc.git
cd bluebloom-lhdc
tools/install-app.sh
```

`install-app.sh` builds the app, installs it to `/Applications` (replacing any copy there) and opens it.

## Usage

- Click the Blue Bloom icon in the menu bar to turn it on or off, pick headphones, and change the codec or quality from the streaming card.
- If your headphones offer a separate LHDC mode, enable it in the manufacturer's app and reconnect them to the Mac. Choose **LHDC V5** and **Adaptive** or a fixed bitrate in the streaming card.
- Blue Bloom connects when you pick the headphones or click **Connect**, and when the headphones connect to the Mac by themselves, for example when you turn them on. It doesn't connect or retry on its own.
- **Settings** has General, Codecs, Audio, Devices, Advanced and About.
- To remove everything, use **Settings › Advanced › Uninstall Blue Bloom…**. It removes the audio device, the AWDL helper (if installed), the login item, settings and log, then moves the app to the Trash.

## Reporting problems

The developer doesn't have most headphones, so logs are what make a problem fixable.

1. Right after the problem happens, open **Settings › Advanced › Export Diagnostics…**. It saves `BlueBloom-Diagnostics-<date>.zip` to your Desktop with Blue Bloom's logs and the last two hours of the macOS Bluetooth log. Bluetooth addresses are masked; device names are included.
2. Use the **Bug report** form and attach the zip. The form also asks for the summary from **Copy Diagnostics**. [Open an issue](https://github.com/Ryan83602/bluebloom-lhdc/issues/new/choose)

Headphones that haven't been tested yet are very welcome: the **Headphones report** form collects how Blue Bloom works with yours, good or bad. You can write in English or Chinese.

## Development

```sh
bazel build //App:BlueBloom //CLI:bluebloom
bazel run //tools/codectest:sbc_roundtrip    # also aac_roundtrip, ldac_roundtrip
```

The command-line tool `bluebloom` is mainly for development:

```sh
bazel-bin/CLI/bluebloom list                 # paired devices
bazel-bin/CLI/bluebloom probe "<name>"       # codecs the headphones declare
bazel-bin/CLI/bluebloom codectest            # encode a test tone with every codec, no headphones needed
```

UI text is localized with String Catalogs. After changing it, run `zsh tools/i18n/update-strings.sh`, add translations to `tools/i18n/translations/<language>.json`, then run `python3 tools/i18n/apply-translations.py`.

## Credits

- Jonathan Lu created Blue Bloom. [Original project](https://github.com/jonathanlu98/bluebloom)
- Ryan83602 maintains this LHDC fork. [GitHub profile](https://github.com/Ryan83602)
- The LHDC V5 encoder comes from WillyBilly06 and the Android Open Source Project. [LHDC-V5-Encoder](https://github.com/WillyBilly06/LHDC-V5-Encoder)
- The LHDC V2–V4 and LLAC encoders come from the LHDC Codec Library maintained by bcyj. [LHDC_Codes](https://github.com/bcyj/LHDC_Codes)

## License

The original Blue Bloom sources retain their MIT license. The combined app with the LHDC V2–V4 and LLAC encoders is distributed under GPL-3.0. The full notices also appear in **Settings › About**. [MIT license](LICENSE) · [GPL-3.0](third_party/lhdc_legacy/LICENSE) · [Third-party licenses and source revisions](third_party/README.md)

LHDC and LLAC are trademarks of Savitech Corporation. LDAC is a trademark of Sony Corporation. aptX is a trademark of Qualcomm Technologies, Inc. Bluetooth is a registered trademark of Bluetooth SIG, Inc. Other names are trademarks of their respective owners. Blue Bloom is not affiliated with, endorsed by or certified by any of them, and is provided as is, without warranty.
