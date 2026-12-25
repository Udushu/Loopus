---
name: Loopus
description: A calm, read-only view of Nightscout data from DIY Loop, drawn like a field-guide plate.
colors:
  fog-ground: "#EEF0EC"
  fog-plate: "#F7F8F5"
  wolf-ink: "#1B2629"
  lichen-ink: "#55625D"
  hairline: "#C6CDC7"
  moss-range: "#DCE3DB"
  moss-tight: "#C2CFC3"
  sage: "#4F7559"
  sage-soft: "#7F9C86"
  rust-low: "#8E4A3E"
  rust-wash: "#EAD5CE"
  ochre-high: "#7A6230"
  ochre-wash: "#ECE3CC"
  night-ground: "#0D1315"
  night-plate: "#151D20"
  night-ink: "#E3E8E4"
  night-lichen: "#9AA6A0"
  night-hairline: "#2A3538"
  night-range: "#16211D"
  night-tight: "#25392E"
  night-sage: "#93B79D"
  night-sage-soft: "#5F7F68"
  night-low: "#D69384"
  night-low-wash: "#3A2521"
  night-high: "#CDB17A"
  night-high-wash: "#352E20"
typography:
  numeral:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "6rem"
    fontWeight: 200
    lineHeight: 0.86
    letterSpacing: "-0.045em"
    fontFeature: "tnum"
  bignum:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "3.5rem"
    fontWeight: 200
    lineHeight: 0.95
    letterSpacing: "-0.04em"
    fontFeature: "tnum"
  large-title:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "2.125rem"
    fontWeight: 700
    lineHeight: 1.1
    letterSpacing: "-0.025em"
  title:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "1.375rem"
    fontWeight: 400
    lineHeight: 1.1
    letterSpacing: "-0.01em"
    fontFeature: "tnum"
  body:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 400
    lineHeight: 1.35
  subheadline:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "0.9375rem"
    fontWeight: 400
  footnote:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "0.8125rem"
    fontWeight: 400
  plate-label:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "0.6875rem"
    fontWeight: 600
    letterSpacing: "0.08em"
rounded:
  flag: "4px"
  segment: "9px"
  group: "12px"
  sheet: "14px"
  icon: "26px"
spacing:
  inset: "16px"
  screen: "20px"
  group-gap: "22px"
components:
  button-primary:
    backgroundColor: "{colors.wolf-ink}"
    textColor: "{colors.fog-ground}"
    rounded: "{rounded.group}"
    height: "50px"
  button-secondary:
    backgroundColor: "{colors.fog-ground}"
    textColor: "{colors.wolf-ink}"
    rounded: "{rounded.group}"
    height: "50px"
  segmented-control:
    backgroundColor: "{colors.hairline}"
    textColor: "{colors.wolf-ink}"
    rounded: "{rounded.segment}"
    height: "36px"
  segment-selected:
    backgroundColor: "{colors.fog-plate}"
    textColor: "{colors.wolf-ink}"
    rounded: "{rounded.segment}"
  grouped-list:
    backgroundColor: "{colors.fog-plate}"
    textColor: "{colors.wolf-ink}"
    rounded: "{rounded.group}"
    padding: "10px 16px"
  flag:
    textColor: "{colors.ochre-high}"
    typography: "{typography.plate-label}"
    rounded: "{rounded.flag}"
    padding: "1px 7px"
---

# Design System: Loopus

## Overview

**Creative North Star: "The Field Guide Plate"**

Every Loopus screen is drawn like a plate in a naturalist's field guide: a fog-grey ground, wolf-ink linework, a thin hand-set numeral, and small-caps labels joined to the data by fine leader lines. The plate does not decorate the reading. It explains it: the source, the age, the band and the gaps are all labelled where they sit.

The world comes from the app icon. The wolf gives the ink. The open green ring around it gives the freshness ring on Live, and its green is muted to sage for the rest of the interface. Dark mode is the same plate at night in a forest, not an inverted light mode: deep green-black ground, pale lichen ink, moss tints that keep their order.

This rejects the rounded health card, the hospital chart, the fitness dashboard and anything playful. There are no filled cards, no gradients, no shadows on content, and no colour used for decoration.

**Key Characteristics:**
- One thin numeral per screen carries the main reading. Everything else is smaller and quieter.
- One-pixel hairline rules and ruled strips divide the content. No boxes and no cards.
- Leader lines with small-caps labels attach an explanation to the chart point it explains, only when nothing else on the screen says it.
- The normal state is silent. Status text appears when something is wrong.
- Neutral greys with a green cast, one muted sage accent, and rust and ochre only where glucose is low or high.
- Missing data is drawn as hatching, never as a blank or a zero.

## Colors

A fog-and-moss palette of green-cast neutrals: one muted accent, and two earth tones kept for glucose meaning.

### Primary
- **Sage** (#4F7559; night #93B79D): the logo ring, muted. Active tab, navigation buttons, the freshness ring, actions in lists, and the "on" toggle. Never used to fill large areas.
- **Sage Soft** (#7F9C86; night #5F7F68): secondary sage, for the ring track and quiet marks on a chart.

### Glucose meaning
- **Rust** (#8E4A3E, wash #EAD5CE; night #D69384, wash #3A2521): low and very low bands, the destructive "Delete local data" row, the 403 error mark.
- **Ochre** (#7A6230, wash #ECE3CC; night #CDB17A, wash #352E20): high and very high bands, warnings, the "data older than 15 minutes" mark, flags on meal rows.

### Chart lines (ADR 0018)
For lines and marks in charts only, the same in every palette. Words, washes and report bands keep rust and ochre.
- **Line Amber** (#A66E00; night #E9B44C): glucose above the user's range, and a forecast that ends above it.
- **Line Red** (#A61C28; night #EF5B55): glucose below the user's range, and a forecast that ends below it.
- **Day Blue** (#1F68BC; night #4AA3E6), **Day Plum** (#A23E7C; night #D46BAA), **Day Green** (#26730E; night #55A144): the closest, second and third closest day. Only for whole days compared with each other, always with their own dash.
- Settings › Display › Chart colours › Monochrome draws them in wolf ink, and the compared days in the accent.

### Range tints
- **Moss Range** (#DCE3DB; night #16211D): the user's in range, shaded lightly behind every glucose chart (ADR 0003).
- **Moss Tight** (#C2CFC3; night #25392E): the user's tight range, shaded darker on top of the in range.

### Neutral
- **Fog Ground** (#EEF0EC; night #0D1315): the screen background.
- **Fog Plate** (#F7F8F5; night #151D20): grouped lists, the selected segment, sheets.
- **Wolf Ink** (#1B2629; night #E3E8E4): primary text, the observed glucose line, primary button.
- **Lichen Ink** (#55625D; night #9AA6A0): secondary text, units, plate labels.
- **Hairline** (#C6CDC7; night #2A3538): every one-pixel rule.

### Palettes (Settings › Palette)
The user can choose one of five muted palettes. Each palette is a pair: a light version and a dark version. Appearance (System, Light or Dark) picks which of the pair is shown. The tokens above are the default palette, Sage. A palette replaces only the neutrals (ground, plate, ink, lichen ink, hairline), the accent (sage, sage soft) and the range tints. Rust and ochre stay the same in every palette.

| Palette | Character | Light: ground / ink / accent / range / tight | Dark: ground / ink / accent / range / tight |
|---|---|---|---|
| **Sage** (default) | From the logo ring | #EEF0EC / #1B2629 / #4F7559 / #DCE3DB / #C2CFC3 | #0D1315 / #E3E8E4 / #93B79D / #16211D / #25392E |
| **Harbour** | Cool slate and sea mist | #ECEFF1 / #1A2530 / #46657F / #D9E1E7 / #BECBD6 | #0C1217 / #E2E7EB / #8FAAC2 / #141F28 / #21313E |
| **Heather** | Grey violet | #EFEEF1 / #221F2B / #685A7C / #E1DDE7 / #CCC4D7 | #121016 / #E7E4EB / #B3A5C6 / #1E1A27 / #312940 |
| **Dune** | Warm sand and juniper | #F1EEE8 / #2A2620 / #5F6B48 / #E4E2D6 / #D0D1BE | #14120F / #EAE6DF / #AEB892 / #1D1E16 / #2C2F21 |
| **Graphite** | Almost monochrome | #EEEEED / #1E1F21 / #3F4A52 / #E0E1E1 / #C9CBCC | #0F1011 / #E6E6E5 / #B9C1C7 / #191B1D / #282B2E |

Plate, lichen ink, hairline and sage soft for each palette are defined in `PALETTES` in `mocks/screens.html`. In every palette and mode, lichen ink and accent text reach at least 4.5:1 against the ground and the plate.

### Named Rules
**The Fixed Meaning Rule.** A palette may change the neutrals, the accent and the range tints, but never the low and high colours. Glucose meaning must look the same whichever palette is chosen. A new palette is accepted only when it is muted (low chroma), has both a light and a dark version, and passes 4.5:1 for secondary and accent text.

**The Earth Tones Mean Glucose Rule.** Rust and ochre appear only where they carry the low or high meaning, or an error or warning. They are never decoration, and always come with a label or hatching, because colour alone never carries meaning.

**The Night Plate Rule.** Dark mode has its own values for every token. Do not compute it by inverting the light palette.

## Typography

**Display Font:** SF Pro Display (system), at weight 200 for numerals and 700 for large titles.
**Text Font:** SF Pro Text (system) for everything else. All type follows Dynamic Type; the sizes below are the default-size values.

The thin display numeral is the signature: the reading reads as a measurement written on a plate, not as a big bold metric. Every number uses tabular figures.

### Hierarchy
- **Numeral** (200, 96 pt, line-height 0.86, -0.045em): the current glucose on Live. One per screen.
- **Big number** (200, 56 pt, -0.04em): the lead figure on Insulin and similar summary screens.
- **Large title** (700, 34 pt, -0.025em): the iOS navigation title.
- **Title** (400, 22 pt, tabular): values in ruled strips (IOB, COB, coverage).
- **Body** (400, 17 pt): rows, buttons, trend line.
- **Subheadline** (400 or 600, 15 pt): list rows, section titles, meal headings.
- **Footnote** (400, 13 pt): explanations under a section, sources and ages.
- **Plate label** (600, 11 pt, +0.08em, uppercase): the label above a value in a strip, table headings, group titles in Settings, and chart leader labels. 11 pt is the smallest text.

## Layout

Native iOS structure: navigation bar with a large title, a five-tab bar (Live, Reports, Insulin, Analysis, Settings), segmented controls for the time window, inset grouped lists in Settings and sheets. Content sits on a 20 pt screen margin. Grouped lists use a 16 pt inset and a 22 pt gap above each group title.

Data groups are **ruled strips**: two to four equal columns separated by vertical hairlines, with a hairline above and below. The first viewport on Live holds, in order: the numeral with unit, trend and age; the freshness ring; the range status; the freshness line, only when the reading is not current; the last few hours chart; the window segment; and the Loop strip (IOB, COB, eventual, last cycle). Reports leads with time in bands, then each day, coverage, the user's ranges, statistics and the AGP.

Touch targets are 44 pt or larger.

## Elevation & Depth

Flat. Depth comes from tone (fog ground against fog plate) and hairlines, not from shadows. The only shadows are native iOS ones: the selected segment of a segmented control (`0 1px 3px rgba(0,0,0,.12)`), the toggle knob, and the app icon tile on the first-launch screen. The tab bar uses the system material blur over the ground.

**The No Lifted Cards Rule.** Content is never raised on a shadowed card. If something needs separating, use a hairline or a plate tone.

## Shapes

Corner radii follow iOS: 12 pt for grouped lists and buttons, 9 pt for segmented controls, 14 pt for the sheet top, 4 pt for flags, and the system squircle for the app icon. Charts, strips and notes have no corners at all: they are ruled, not boxed. Missing data is a diagonal hatch, both in charts (gap areas) and in band and insulin bars (unknown types).

## Components

**Freshness ring.** The signature component, taken from the logo's open ring. A thin sage arc around the trend arrow, open at the upper left (centred about 10 o'clock), as in the logo. The gap widens as the reading ages: 48° when current, 95° from 10 minutes, 150° and dashed from 15 minutes, when the arrow is replaced by the age ("23m"). Display only: it is never an alarm.

**Plate chart.** Range tints behind the line (in range light, tight range darker). Solid observed line, in wolf ink inside the user's range, line amber above it and line red below it, dashed forecast in one colour set by where it ends (ADR 0018) and named "Loop forecast" in the legend, hatched gaps labelled "No data 35 min", whole-hour ticks, and value labels on the right. On Live only gaps carry leader labels, two at most: the numeral and the Eventual cell already state the latest reading and the forecast. Each label is in plate-label type with a one-pixel leader.

**Ruled strip.** Two to four columns: plate label, title-size value with a small unit, and a footnote line (source, age, or "negative is valid").

**Note.** A hairline above, an icon and a bold line, then a footnote. Used for offline, stale and error states. No box, no fill.

**Buttons.** Primary: wolf ink fill, fog-ground text, 50 pt high, 12 pt radius. Secondary: one-pixel ink outline. Pressed states use the system highlight.

**Segmented control.** Native: a 7% ink track, the selected segment on fog plate with the native shadow.

**Grouped list.** Native inset grouped: fog-plate group, hairline separators, lichen-ink values, a muted chevron. Action rows use sage; the destructive row uses rust.

**Flag.** Outlined ochre plate label with a warning icon, for confounders on meal rows ("Overlaps another meal").

**Day cell.** One cell per whole day on Insulin: total, and a stacked split bar (basal, auto bolus, manual bolus, unknown hatched). A partial day has a dashed outline and says "subtotal" or "so far", never a made-up total.

## Do's and Don'ts

### Do:
- **Do** keep one thin numeral (weight 200) per screen and let everything else step down.
- **Do** show the age of every reading ("27 min ago"). Live does not name the sensor.
- **Do** draw missing time as hatching with a label, and show unavailable values as "—" with "unavailable".
- **Do** shade the user's in range lightly and the tight range darker on top, on every glucose chart.
- **Do** keep every token's dark value from the Night Plate set.
- **Do** use the app icon as provided: on the first-launch screen (112 pt tile) and in Settings › About (30 pt). Nowhere else.

### Don't:
- **Don't** put content on filled or shadowed cards.
- **Don't** use rust or ochre for anything that is not low, high, a warning or an error.
- **Don't** use colour alone: pair it with a label, an icon or hatching.
- **Don't** put an uppercase label above a section heading as decoration. Plate labels sit above values, not above titles.
- **Don't** show a trend arrow on a reading older than 15 minutes.
- **Don't** use gradients, gradient text, glows, or a playful or clinical tone.
