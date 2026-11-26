# Woody app icon

<img src="woody.png" width="128" height="128" alt="A chestnut stag beetle on maple growth rings"/>

A chestnut stag beetle rests across the growth rings of a maple tree. Its mandibles follow a male *Lucanus cervus* specimen photographed by Didier Descouens at the Muséum de Toulouse. [Specimen photograph](https://commons.wikimedia.org/wiki/File:Cerf-volant_MHNT_Dos.jpg)

The exporter uses a separate drawing at 16 and 32 physical pixels to keep the mandibles open and the legs distinct. Larger sizes use the full artwork. [Small drawing](small.svg) · [Full artwork](artwork.png) · [Design prompts](prompt.txt)

Run `swift scripts/create-icon.swift .build/tools/Woody.icns` from the project root to generate the ten macOS representations. At 1024 pixels, the centered tile is 824 pixels wide with 100 pixels of transparent margin on each side. [1024-pixel preview](woody.png)
