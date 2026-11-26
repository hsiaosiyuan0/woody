# Woody app icon

<img src="woody.png" width="128" height="128" alt="A folded blue W on a white rounded square"/>

A blue ribbon forms Woody’s initial. The darker return face separates the two folds. The brighter right end rises above the left.

[woody.svg](woody.svg) is the editable master for the app. [woody.png](woody.png) is its 1024-pixel macOS export. Run `swift scripts/create-icon.swift .build/tools/Woody.icns` from the project root to build the icon set. The exporter applies the white tile’s corner mask and transparent outer margin at each size.

The reference was the user’s screenshot of the VS Code icon. The [initial sketch](concepts/folded-w/imagegen.png) was created with built-in imagegen using the [design prompt](concepts/folded-w/prompt.txt). The production SVG defines the outline, folds and spacing.
