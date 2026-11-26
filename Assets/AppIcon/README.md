# Woody cowboy hat, scarf and lasso icon

The selected source is [woody-cowboy.png](woody-cowboy.png). A warm tan cowboy hat is viewed at a gentle three-quarter angle, with a coral-red neckerchief tied around its crown as the hatband, against a powder-blue background. A pale golden looped lasso nestles beneath the lower-left brim, with a short curved rope end. The polished hat and scarf retain their previous composition.

The artwork was edited with the built-in imagegen tool on 2026-11-26. The [original concept](concepts/20261126-hat-band/hat-band.png), [polished hat](concepts/20261126-hat-band/hat-band-polished.png) and [current lasso artwork](concepts/20261126-hat-band/hat-band-lasso.png) are preserved. Exact prompts are recorded for [generation](concepts/20261126-hat-band/prompts.json), [polishing](concepts/20261126-hat-band/polish-prompt.json) and [adding the lasso](concepts/20261126-hat-band/lasso-prompt.json).

`scripts/create-icon.swift` exports the standard ten macOS representations from 16px through 1024px, applying a rounded tile and transparent outer margin. The app bundle uses `WoodyCowboy.icns`; native startup applies it to the running Dock item.

## Final imagegen edit prompt

> Use case: precise-object-edit
> Edit target: the supplied finished cartoon cowboy hat icon.
> Primary request: add a classic cowboy LASSO rope as one small supporting element. Keep the approved hat and red neckerchief design very closely.
>
> Lock these invariants: the same single three-quarter-view honey-tan cowboy hat, its existing shape, tilt, position, scale, warm-brown linework and matte 2D cartoon drawing; the same coral-red neckerchief wrapped around the crown, with the same small knot and two short ends at upper right; the same full-bleed pale powder-blue square background.
>
> Add only this: a loosely looped pale golden hemp lasso nestled behind and below the lower-left part of the brim, as though the hat rests on a small loop of cowboy rope. One relaxed oval rope loop peeks out from under the brim and one short gently curving free end sweeps a little toward the lower center. The hat naturally overlaps and occludes part of the rope, making a unified arrangement rather than floating separate symbols. A small natural honda knot can identify the lasso. Give the rope a clean substantial rounded stroke and just a few broad diagonal twist marks, with muted warm-brown edges. Keep it legible at small app-icon sizes; no fine fibers, thin ornamental lines or excessive coils.
> Composition: the hat remains dominant. The visible loop is roughly one-third of the hat's width and stays in the existing lower-left/lower-center negative space, inside the safe margins. Keep the red scarf knot on the upper right unobstructed. The rope must not encircle the whole icon or form a badge frame, halo or border.
> Palette and style: pale honey rope #EAC68A with soft cocoa definition, harmonious with the existing tan, coral red and airy blue. Match the exact same friendly hand-drawn 2D cartoon style and restrained line weight. Minimal flat cel shading, matte clean fills. No glossy highlights, illumination gradients, texture or 3D material.
>
> No other new elements. No person, face, head, neck, collar, shirt, star, weapons, skulls, symbols, lettering, watermark, scene, device or comparison grid. Preserve all existing artwork except where natural overlap with the new lasso requires it. One finished square app-icon illustration.
