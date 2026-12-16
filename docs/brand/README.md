# Brand assets

- `loopus-source.png`: the owner's original icon artwork (1254 px, white background).
- The app icon `App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` is made from it: a square crop centred on the artwork with a 12% margin, scaled to 1024 × 1024 px, saved as a 24-bit PNG without alpha (App Store icons must be opaque). iOS adds the rounded corners.
- `loopus-source-dark.png`: the owner's dark version of the artwork (1254 px, near-black background).
- The dark icon `AppIcon-1024-dark.png` (same folder) is made from it: scaled and moved so the artwork has the same size and position as in the light icon, with the thin strip above the source filled with its background colour. Also 1024 × 1024 px, 24-bit, without alpha.
- `BrandMark.imageset` holds copies of both icons for first launch and Settings › About, because `Image("AppIcon")` does not work.

The Home Screen icon follows the iPhone's Home Screen setting and needs iOS 18 or later; iOS 17 always shows the light icon. The logo inside the app follows the appearance set in Loopus, on every supported iOS version. There is no tinted icon file, so iOS makes the tinted version itself.

To change an icon, replace its PNG with another opaque 1024 × 1024 PNG, keep the file name, and copy it over the matching `BrandMark` file.
