# MyDraw

MyDraw is a macOS fork of [ExcalidrawZ](https://github.com/chocoford/ExcalidrawZ) for local drawing and research figures. It keeps Excalidraw's editable file format, real-time collaboration and presentation tools.

## Install

Download the Apple Silicon ZIP from [Releases](https://github.com/yanmengdie/ExcalidrawZ/releases), unzip it and drag MyDraw into Applications. The app requires macOS 14 or later. The build is ad-hoc signed, so macOS may ask you to approve its first launch in Privacy & Security.

## Use

- Link an iCloud Drive folder from the sidebar to sync its drawing files through macOS. Right-click drawings to reveal them in Finder or start a collaboration room. Right-click a linked folder to open it in Finder or create a subfolder.
- Open **Settings → Backups → Show Autosave Recovery in Finder** to find the current and previous recovery copies. Copy a recovery file to your drawing folder before editing it.
- Select **Times New Roman** from the canvas font list when it is installed on the Mac. Manage additional system fonts under **Settings → Fonts**.

## Build

Run `./script/build_mydraw.sh` with Xcode installed. The script fetches and verifies the editor bundled in ExcalidrawZ 2.5.1 and creates an ad-hoc signed ZIP in `build/`.

The project is distributed under the [MIT License](LICENSE).
