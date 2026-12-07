---
id: SU-9004
title: Accessibility features
category: accessibility
type: reference
order: 1
summary: VoiceOver, Reduce Motion, Music Haptics, and text size in Luma Music.
keywords: [accessibility, VoiceOver, Reduce Motion, Music Haptics, text size, contrast]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [lyrics, play-music, widgets]
---

Luma Music follows iOS accessibility settings. Screen reading, reduced motion, haptics, and text size work with the settings you already use.

## VoiceOver

- Buttons, settings rows, and playback controls have accessibility names.
- The player bar and Now Playing controls read their role and state.
- Album covers are treated as decorative and may not be read; the song title and artist are read instead.
- Rows in lists read their title together with a supporting description.

Turn VoiceOver on in iOS Settings → Accessibility → VoiceOver.

## Reduce Motion

With Reduce Motion on, these movements are reduced:

- The moving background in Now Playing
- Screen transitions and list animations
- The progress animation on the library preparation screen

Turn it on in iOS Settings → Accessibility → Motion → Reduce Motion.

## Music Haptics

On supported devices, Music Haptics lets you feel the music.

1. Turn on iOS Settings → Accessibility → Music Haptics.
2. In Luma Music, go to **Settings → Music → Audio → Song Transitions**.
3. Turn on **Music Haptics**.

- If the device doesn't support Music Haptics, the item may not appear or may not respond.
- It can affect battery use.

## Text size

- Text that follows the system size changes in iOS Settings → Display & Brightness → Text Size.
- Lyrics and pronunciation have their own size in **Settings → Display & Lyrics → Lyrics & Translation → Lyrics Text Size**.
- With larger text, list rows can show less information.

## Contrast and color

- Background and text colors are adjusted to stay readable in light and dark mode.
- With **Increase Contrast** on in iOS Settings → Accessibility → Display & Text Size, edges and text become clearer.
- Text over colors taken from album covers is adjusted to keep contrast.

## Sound and haptics

- Haptic feedback for actions such as play and pause follows the iOS haptics settings.
- Music plays in silent mode; the ring/silent switch affects alerts only.

## If something seems wrong

- If VoiceOver doesn't read a control, reopen the app and check again.
- If text is cut off, reduce the system text size slightly or adjust the lyrics text size.
- In a [problem report](report-a-problem.md), include the accessibility feature you use and the screen where it happened.

## Learn more

- [View lyrics](lyrics.md)
- [Play music](play-music.md)
- [Use Luma widgets](widgets.md)
