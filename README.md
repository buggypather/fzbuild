# fzbuild

Build Android apps from their source code **on your phone**, in [Termux](https://termux.dev). No computer needed.

Put an app's source in one folder (the ZIP from GitHub's **Code → Download ZIP**, or `fzbuild get <link>`), run `fzbuild`, and install the APK it makes. It builds every app in the folder in one go.

It was made for [File Zone](https://github.com/buggypather/open-buggy), which keeps everything it makes under `Documents/fz`, but it works without File Zone too: the folders are just folders.

## Install

1. Install Termux from [F-Droid](https://f-droid.org/packages/com.termux/) or [GitHub](https://github.com/termux/termux-app/releases).
2. Let Termux see your storage, then tap **Allow**:
   ```bash
   termux-setup-storage
   ```
3. Get fzbuild and make it a command:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/buggypather/fzbuild/main/fzbuild.sh -o $PREFIX/bin/fzbuild
   chmod +x $PREFIX/bin/fzbuild
   ```
4. Set up the build tools once. This installs Java 17 and 21, aapt2, git and the Android SDK (a few hundred MB):
   ```bash
   fzbuild setup
   ```

## Use

```bash
fzbuild get https://github.com/owner/app   # download an app's source (or drop its .zip in the sources folder)
fzbuild                                    # build every app in the sources folder
fzbuild app                                # build only apps whose folder name contains "app"
fzbuild list                               # what's there, and what's built
```

| Folder | What's in it |
|---|---|
| `Documents/fz/sources` | App sources: folders or GitHub ZIPs (unpacked for you) |
| `Documents/fz/builds/<app>` | The APK(s) and `build.log` |

Tap an APK in your file manager to install it. The first build of each app downloads Gradle and the app's libraries, so it can take 10–30 minutes. Later builds are much faster.

### Settings

Put them before the command, e.g. `FZ_SRC=~/my-apps fzbuild`.

| Setting | Default | What it does |
|---|---|---|
| `FZ_SRC` | `Documents/fz/sources` | Where app sources are |
| `FZ_OUT` | `Documents/fz/builds` | Where APKs go |
| `FZ_TASK` | `assembleDebug` | The Gradle task to run |
| `FZ_NATIVE` | `0` | `1` = also try apps with C/C++ code (needs an ARM NDK in `ANDROID_NDK_HOME`) |
| `FZ_TOOLS_URL` | Google's command-line tools ZIP | A newer SDK tools download, if Google moves it |

## How it works

- **Google's aapt2 is made for PCs** and won't run on a phone, which is the usual reason Android builds fail in Termux. `fzbuild setup` points Gradle at Termux's own aapt2 (`android.aapt2FromMavenOverride` in `~/.gradle/gradle.properties`).
- **Android won't run programs from shared storage**, so each app is copied into Termux's own storage (`~/fzbuild/work`) and built there. Only what changed is copied again.
- **The right Java**: Java 21 for apps on Gradle 8.5 or newer, Java 17 for older ones.
- **Missing Android versions** an app compiles against (its `compileSdk`) are downloaded before it builds.

## Limits

- **Apps with C/C++ code are skipped.** Android's NDK is only made for PCs. ARM builds exist (see [lzhiyong/termux-ndk](https://github.com/lzhiyong/termux-ndk)); set `FZ_NATIVE=1` and `ANDROID_NDK_HOME` to try one. Otherwise, build those apps with GitHub Actions on your own fork. Shizuku and its forks are in this group.
- **Debug builds are signed with a debug key.** They install fine, but won't update a copy of the same app from a store. Uninstall that one first.
- **64-bit ARM phones** are what it's written for; it needs a few GB free and works best with 4 GB of memory or more.
- **Untested on many phones so far.** If a build fails, please [open an issue](https://github.com/buggypather/fzbuild/issues) with the end of `build.log` and your phone's model and Android version.

## Licence

MIT. See [LICENSE](LICENSE).
