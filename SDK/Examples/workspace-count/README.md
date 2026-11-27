# Workspace File Count

This Go plugin adds **Count files** to the right side of the status bar. Click it to count non-hidden regular files directly inside the workspace folder. Clicking again refreshes the count.

From the repository root, run these commands to add it to the native fixture on your Mac.

```sh
mkdir -p Fixtures/native/.woody/extensions/workspace-count
cp SDK/Examples/workspace-count/woody-plugin.json Fixtures/native/.woody/extensions/workspace-count/
(cd SDK/Examples/workspace-count && go build -o ../../../Fixtures/native/.woody/extensions/workspace-count/plugin .)
```

Open `Fixtures/native` in Woody. Edit `contributes.menus` in the manifest to change the side, order or visibility condition. The command updates the same item in place through `Host.UpdateBarItem`.
