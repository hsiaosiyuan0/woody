# Solar icon subset

Solar Icon Set is created by **480 Design / Damir Tuarshe** and is licensed under
[Creative Commons Attribution 4.0 International (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/).

- Original collection: https://www.figma.com/community/file/1166831539721848736
- Official SVG repository: https://github.com/480-Design/Solar-Icon-Set
- Pinned SVG revision: `44017167688b49109d88ae6a98979b23d8950db0`
- License metadata: https://github.com/iconify/icon-sets/blob/master/collections.json
- Full license text: `LICENSE.txt` (the CC BY 4.0 legal text distributed by
  https://github.com/spdx/license-list-data/blob/main/text/CC-BY-4.0.txt).

`svg/` contains the 44 original Solar SVGs available to Woody and its plugins.
The file details button uses **Bold Duotone**. The menu dots and debug stop use
**Bold**. The remaining icons use **Linear**.
`manifest.json` records the upstream path, pinned source URL and
SHA-256 of every SVG. Upstream names, including their original spelling, are
preserved in that manifest.

`Editor/src/icons.ts` embeds this subset with semantic aliases. Its only artwork
transformation replaces fixed black stroke/fill colors with `currentColor` so
the icons follow Woody's theme. SVG path and shape geometry, 24 × 24 view boxes
and original 1.5 px strokes are preserved. Presentation classes, accessibility
attributes and a `data-solar-name` source identifier are added to each SVG.

Solar icons are independent of Woody's own source license. Their use does not
imply endorsement by the icon authors.
