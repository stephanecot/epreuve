# Épreuve

A native macOS app that shows exactly what your printer will output, before you print a PDF or an image.

Available in English and French. *Épreuve* is the French word for a printer's proof.

![Two-sided preview of a document](docs/preview.png)

## Features

- **Accurate preview**: sheets, printer margins, orientation, scale, black and white.
- **Two-sided printing**, bound like a book or a notepad. If the printer can't flip the paper itself, an illustrated guide shows how to reload the stack, with a test before printing the rest.
- **Page selection**: a checkbox on each page, or a range such as `1-4, 7`.
- **Page order**: drag a thumbnail to move a page.
- **Spreads**: split the double pages of a booklet into single pages.
- **Several pages per sheet**, from 2 to 9.
- **Posters**: spread a large page over several sheets to assemble, at actual size or enlarged.
- **Several files**: combine PDFs and images (JPEG, PNG, HEIC, TIFF) into one print job.
- **Paper-free simulation**: save the result as a PDF instead of printing it.

| Manual two-sided printing | Poster over several sheets |
| --- | --- |
| ![Guide to reloading the stack](docs/two-sided.png) | ![How a poster is split into sheets](docs/poster.png) |

## Install

Requires macOS 15 or later, on an Apple silicon or Intel Mac.

1. Download `Epreuve.zip` from the [latest release](https://github.com/stephanecot/epreuve/releases/latest).
2. Unzip it and drag `Epreuve.app` to Applications.
3. The app is not notarized by Apple, so macOS blocks it the first time you open it. Go to System Settings > Privacy & Security and click **Open Anyway**.

The release can be older than the code in this repository. To get the latest changes, build the app yourself as described below.

## Language

The app follows your Mac's language: French if your Mac is in French, English otherwise. To choose a different language for Épreuve only, go to System Settings > General > Language & Region > Applications.

Version 1.0 is in French only. English is in the current code and will be in the next release.

## Compatibility

Épreuve works with the printers installed in macOS. It reads paper sizes, color, quality and two-sided support from each printer's driver. It has only printed on paper with an HP Smart Tank 5100; other drivers were tested without paper. Start with a single page on a new printer.

## Build

Requires Xcode 16 or later.

```bash
git clone https://github.com/stephanecot/epreuve.git
cd epreuve
xcodebuild -project Epreuve.xcodeproj -scheme Epreuve -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Epreuve.app
```

## Test

The tests never print: they write to a PDF instead.

```bash
xcodebuild -project Epreuve.xcodeproj -scheme Epreuve -destination 'platform=macOS' -derivedDataPath build test
```

`testPrintedOutputMatchesPreview` compares the preview with the print output. To try a real document, put `TEST_RUNNER_EPREUVE_PDF=/path/to/file.pdf` before the command.

## Code

The preview and the print job share one drawing function, `SheetRenderer.draw`.

- `Layout.swift`: page layout (scale, margins, pages per sheet, two-sided, posters)
- `Language.swift`: interface language; each text is written as `L("français", "English")`
- `SheetRenderer.swift`: sheet drawing
- `SourceFile.swift`: opens PDFs and images, merges several files
- `PrinterService.swift`: printers, paper sizes, printable areas
- `PrinterDriver.swift`: capabilities read from the driver, paper path
- `PrintJob.swift`: output to the print system or to a PDF
- `FlipGuide.swift` and `Calibration.swift`: manual two-sided printing

Code comments are in French.

## License

[MIT](LICENSE)
