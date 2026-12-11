# Design System: Hobs Voice Settings

## 1. Visual theme
Use the quiet, compact Hobs profile layout. Place a voice and language section directly below Model, using the same green heading and inset surface as other profile sections. Put language first because it determines the available voices.

## 2. Color palette and roles
- The [Hobíci palette in Google Stitch](https://stitch.google.com/projects/6899033070791147233?node-id=node_6846141251050985680) pairs warm paper (#FEF9F0) with charcoal ink (#353228) in light mode, and a warm charcoal canvas (#0F0E0A) with pale ink (#EBE5D6) in dark mode.
- Sage (#3A6945 light, #A9D0AD dark) marks focus and primary actions. Terracotta (#954A2C light, #FFB59A dark) highlights items that need attention.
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
