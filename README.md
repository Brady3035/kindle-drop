# Kindle Drop

<img src="icon.png" width="128" alt="">

A small Mac app that converts EPUB books and puts them on a Kindle over USB.

<img src="screenshot.png" width="440" alt="Kindle Drop window with a drop area for EPUB files and a list of books on the Kindle">

## Install

You need an Apple Silicon Mac (M1 or newer) with macOS 14 or later. The download includes everything else.

1. Download the `.dmg` from the [latest release](https://github.com/Brady3035/kindle-drop/releases/latest) and drag Kindle Drop into Applications.
2. Open it. macOS will say it can't check the app, because it isn't notarized by Apple. Click Done.
3. Go to System Settings > Privacy & Security, scroll down and click **Open Anyway**. You only need to do this once.

## Use

1. Plug the Kindle in and unlock it.
2. Drop EPUB files onto the window.
3. When each book says "Sent", quit Kindle Drop and unplug the Kindle. If it shows up as a drive in Finder, eject it first.

Copy-protected (DRM) books can't be converted.

## Build

It's plain Swift with no Xcode project. With Xcode or its command line tools installed:

```sh
./build.sh      # builds the app into ~/Applications
./package.sh    # makes a disk image in dist/
```

Both need [calibre](https://calibre-ebook.com) in Applications. The disk image gets a trimmed copy of it inside.

## License

The code in this repo is [MIT](LICENSE). The download includes [calibre](https://calibre-ebook.com) by Kovid Goyal, so the packaged app as a whole is under the [GNU GPL v3](GPL-3.0.txt).
