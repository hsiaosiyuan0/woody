# Woody app icon

<img src="woody.png" width="128" height="128" alt="Wood growth rings with a vermilion text cursor in the cut"/>

Two uneven growth rings trace the end grain of a piece of wood, a play on the name Woody. A square cut opens the outer ring at the lower right and holds the editor’s text cursor.

The [vector master](woody.svg) has separate elements for the deep green tile (`#173A34`), pale wood (`#F3D9A8`) and vermilion cursor (`#FF7555`). The grain is cut out of the wood shape, so the background shows through.

The [1024-pixel PNG](woody.png) includes the native macOS mask. Run `swift scripts/create-icon.swift .build/tools/Woody.icns` from the project root to export all icon sizes.
