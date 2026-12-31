# Control from adb

Obtainium can be controlled from `adb shell` without touching the screen, for scripts and AI agents:

```sh
adb shell "content read --uri 'content://dev.imranr.obtainium.adb/list?updates=true'"
```

- The authority is the package name of the build plus `.adb`, e.g. `dev.imranr.obtainium.fdroid.adb` for F-Droid.
- `help` lists all commands with their parameters, so an agent needs nothing else to start.
- Quote the URI for the shell of the device, as above, and percent-encode the values.
- It works while Obtainium is closed and the screen is off. If Obtainium is open, it shows the changes.

## Answers

The answer is JSON Lines on stdout. Long commands report their progress, and the last line is the result:

```json
{"progress": {"id": "org.example.app", "percent": 40}}
{"ok": true, "result": {}}
```

or

```json
{"ok": false, "error": {"code": "NOT_FOUND", "message": "No such app in Obtainium: org.example.app"}}
```

Look at `ok`: `content` exits with 0 either way. `check` and `update` handle many apps, so they list what failed in `errors` of the result.
Interrupting a command cancels its check or download at the next progress report.

## Installing without a prompt

`update` installs like background updates do, which Android only allows for some apps and installers. What it left out is in `skipped`, with
the reason: `NEEDS_PROMPT`, `TRACK_ONLY`, `BUSY`, or `NO_PERMISSION` if Obtainium may not install apps yet. The shell itself may install anything,
so for the rest download the app with Obtainium (which checks the signature as usual) and install it from the shell:

```sh
# On the device, i.e. inside `adb shell`
U=content://dev.imranr.obtainium.adb
content read --uri "$U/download?id=org.example.app"
# {"ok":true,"result":{"id":"org.example.app","version":"v1.2","versionCode":12,"files":[{"path":"/storage/.../x.apk","size":123}]}}
content read --uri "$U/file?path=/storage/.../x.apk" | pm install -r -S 123 -i dev.imranr.obtainium &&
    content read --uri "$U/installed?id=org.example.app&version=v1.2&versionCode=12"
```

`-i` makes Obtainium the installer of the app, which is one of the things Android wants for updating it in the background later.
Use the package name of your build there. Several files are a base APK and its splits: install them in one session with `pm install-create`
(which takes the `-i`), `install-write` and `install-commit`. Percent-encode the path and the version, a `+` would become a space. Files in
`obb`, which some games have, belong into `/sdcard/Android/obb/<id>/`.

## Input

JSON for `import` and `add` is written first, under any name, and used once:

```sh
adb shell "content write --uri 'content://dev.imranr.obtainium.adb/input/apps'" < apps.json
adb shell "content read --uri 'content://dev.imranr.obtainium.adb/import?input=apps'"
```

To change an app or a setting, `export` it (`settings=true` for the settings), edit the `result` and `import` it. The export leaves out the
tokens of sources, and importing it back keeps those that the app has. What you put into a URL or a request header yourself is included.

## Who can use it

Only `adb shell` and root: the provider requires the `DUMP` permission, which the shell has and apps cannot request from the user, and checks
the UID of the caller. Apps that were given shell access, e.g. through Shizuku, count as the shell.
