# Design System: Hobs Voice Settings

## 1. Visual theme
Use the quiet, compact Hobs profile layout. Place a voice and language section directly below Model, using the same green heading and inset surface as other profile sections. Put language first because it determines the available voices.

## 2. Color palette and roles
- Canvas uses Hobs Fog Green (#F5F8F3) in light mode and Deep Forest (#121813) in dark mode.
- Main text uses Forest Ink (#1C2620) in light mode and Pale Mist (#E3EBE4) in dark mode.
- Moss (#2F6B4A) in light mode and Soft Moss (#8FD3A8) in dark mode provide the sole action accent for focus and saving.
- Use the existing theme for dividers, input states, and surface contrast.

## 3. Typography
Use Geist with the existing profile section title, field labels, and body styles. Keep labels short and let status text wrap.

## 4. Components
Use labelled, full-width pickers for language and voice. The first entry in each picker restores its default. Pair the play and stop icons with visible text. Use the shared profile Save action and the existing unsaved-changes behavior. Show unavailability and playback errors below the relevant controls.

## 5. Layout
Use a single column on phone and desktop. Keep the controls inside the scrollable profile and leave 12 logical pixels between fields. Touch controls have at least 48 logical pixels of vertical space.

## 6. Motion and interaction
Use platform menu transitions with the existing focus and reduced-motion behavior. Show playback through the change from Play sample to Stop.

## 7. Anti-patterns
Avoid decorative illustrations, badges, stacked cards, gradients, glow effects, and ambient motion. Keep device voice identifiers out of display labels whenever a human-readable name is available.
