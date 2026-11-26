# Woody hat and scarf icon

The selected source is [woody-cowboy.png](woody-cowboy.png). A warm tan cowboy hat is viewed at a gentle three-quarter angle, with a coral-red neckerchief tied around its crown as the hatband, against a powder-blue background. The finishing pass refines the brim contour, linework, scarf knot and rounded scarf tips while preserving the selected composition.

The artwork was edited with the built-in imagegen tool on 2026-11-26. The [original concept](concepts/20261126-hat-band/hat-band.png), [polished artwork](concepts/20261126-hat-band/hat-band-polished.png), [original generation prompt](concepts/20261126-hat-band/prompts.json) and [exact finishing prompt](concepts/20261126-hat-band/polish-prompt.json) are preserved.

`scripts/create-icon.swift` exports the standard ten macOS representations from 16px through 1024px, applying a rounded tile and transparent outer margin. The app bundle uses `WoodyCowboy.icns`; native startup applies it to the running Dock item.

## Final imagegen edit prompt

> Use case: precise-object-edit
> Edit target: the supplied cartoon cowboy hat app icon.
> Primary request: give this exact approved design a restrained professional finishing pass. Preserve its identity and composition very closely; this is polish, not a redesign.
>
> Lock these invariants: the same single three-quarter-view tan cowboy hat, same jaunty tilt and overall silhouette, same red neckerchief wrapping the base of the crown as the hatband, same small knot with two short ends at upper right, same powder-blue square background, same object position, scale and generous margins. Retain the warm, friendly 2D hand-drawn cartoon feeling.
>
> Refine only these finishing details:
> - Smooth the brim's flowing outer contour and its underside join, with deliberate clean rounded transitions.
> - Make the restrained warm-brown linework more consistent and slightly softer, avoiding coarse outlines or scratch-like marks.
> - Clarify the small red knot and its two short scarf ends with just the minimum crease shapes; round their tips a little. Keep the bandana integrated with the hat.
> - Clean all fills and background into smooth matte colors without any paper grain, speckle, mottling or blurry texture. Use a restrained flat cel shadow for depth, without glossy highlights or illumination gradients.
> - Balance the honey-tan and biscuit hat colors, muted cocoa contour and warm coral-red scarf against the existing airy pale-blue background. Preserve the palette and keep the small red accent clearly readable.
> - Maintain strong clean shape separation for a 32px Dock icon while keeping the charm of the large illustration.
>
> Keep the artwork simple. No face, eyes, head, neck, shirt, star, badge, symbol, letters, border, watermark, extra object, added shadow outside the hat, 3D effect, gloss, oil, bevel or photorealism. Full-bleed opaque square background; native app export will apply rounded corners. Deliver one finished illustration, not a mockup or comparison sheet.
