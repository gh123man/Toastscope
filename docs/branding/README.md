# Toastscope branding

Toastscope is an independent thermal camera and recorder. Camera manufacturer and model names belong in compatibility information, not the product wordmark or icon. Settings → About Toastscope explains supported hardware and non-affiliation.

The selected icon is the minimalist toast character with thermal glasses and a small smile, approved on October 26, 2026. `toastscope-icon-original.png` is the unchanged 1254 × 1254 generated source. Artwork was created with the built-in image generation tool and refined from the earlier glasses concept. No manufacturer logo or artwork is used.

The opaque, square app asset is 1024 × 1024. The in-app mark is 256 × 256. Both preserve the approved image without cropping or retouching; iPadOS applies the Home Screen mask. Recreate them from the repository root with:

```sh
sips -z 1024 1024 docs/branding/toastscope-icon-original.png --out ThermalProbe/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
sips -z 256 256 docs/branding/toastscope-icon-original.png --out ThermalProbe/App/Assets.xcassets/ToastscopeMark.imageset/ToastscopeMark.png
```

The existing bundle identifiers, capture formats and storage directories remain stable so branding updates preserve installed galleries and preferences. `ThermalProbe/project.yml` remains the canonical project specification.

Naming received an initial US exact-wordmark and web screen, not comprehensive legal clearance or a trademark registration.
