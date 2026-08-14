<!-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved. -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ferret Scan Android — UX/UI Design Guide

> Tenets for anyone (human or AI) building Android UI in this repo. Ferret Scan
> is a **security tool**: its UX must earn trust, make safety states legible,
> and never overstate what it knows. The app is **idiomatic Android / Material 3**
> — we match iOS at the _feature_ level, never by copying iOS chrome.
> Companion docs: `SPEC.md` (architecture + parity contract), `FEATURES.md`
> (feature matrix), `docs/android-ux-audit-2026-07.md` (the audit that seeded
> these tenets).

---

## 1. Navigation

- **The system back gesture must always pop in-app hierarchy, never exit the
  app from a nested screen.** All navigation goes through the app's single
  back stack (navigation-compose). Never add an ad-hoc "overlay" rendered
  outside the back stack.
- **Every destination keeps its state when you leave and return** — filters,
  search text, scroll position. Browse → open → back must land the user
  exactly where they were.
- **Screen state that should survive rotation and process death must be
  saveable** (`rememberSaveable` / nav-entry saved state). If restored state
  can't be resolved (e.g. a file path from a dead session), clear it — never
  let ghost state steer navigation.
- **Global navigation is global.** If a surface (drawer) presents itself as
  app-level navigation, it is reachable from every top-level destination.
- The same action lands in the same place regardless of where it was started
  (e.g. a full-folder scan always concludes the same way).

## 2. Honesty about system status (non-negotiable for a security tool)

- **Never report a clean result you can't stand behind.** If any file could
  not be read, if detectors were disabled, or if low-confidence findings are
  hidden, every "clean"/"All Clear" verdict must carry the caveat.
- **Displayed state must equal actual behavior.** A toggle that says "0 of 12
  detectors enabled" while the engine runs all 12 is the worst class of bug we
  can ship. When a requested state can't be honored, block the action and say
  why — don't silently substitute.
- **Failures are shown, not swallowed.** Every error the code collects must
  have a surface (inline row, snackbar, or grouped screen). If an async action
  fails (e.g. Reveal), the UI must not keep asserting it succeeded.
- **Long operations show progress, announce completion, and can be
  cancelled.** Nothing heavy (re-import, re-scan) runs as a side effect of an
  unrelated action like closing Settings — recompute only when an input
  actually changed.

## 3. Material 3, actually

- **Use M3 components and tokens as designed**: default surface-container
  colors on cards (don't hardcode `surfaceVariant`), `scrollBehavior` on top
  app bars, snackbars for transient outcomes, dialogs only for decisions that
  must block.
- **One SnackbarHost at the root**; prefer act-then-undo over confirm-first
  for low-stakes destructive actions.
- **Interactive things look and feel interactive**: default ripple/focus
  indication on anything that navigates or acts. Indication-free `clickable`
  is reserved for controls that visibly self-indicate — and needs a comment
  justifying it.
- **Menus disable, they don't hide.** Options that are temporarily unavailable
  render disabled with a hint, so users can learn the full option set. An
  active selection must always be visible in its own menu.
- **Icons keep one meaning.** Sort icons for ordering, filter icons for
  narrowing, tune for settings. Never reuse one icon for different concepts.
- **One row system.** List rows share a single composable (or `ListItem`) so
  insets and type styles don't drift screen-to-screen. Draw in `dp`, never raw
  px, inside Canvas.
- Dynamic color (Material You) is a feature, not an obstacle — custom colors
  must be theme-aware and read on both light and dark.

## 4. Accessibility is a launch requirement, not a sweep

- **Every interactive element**: ≥ 48dp touch target, a meaningful accessible
  name (include the object: "Remove report.pdf", not "Remove"), correct role,
  and — for stateful controls — announced state (`toggleable(role=Switch)`,
  `stateDescription` for expanded/revealed).
- **One semantic node per control.** A row that toggles a switch is a single
  toggleable node; the inner Switch gets `onCheckedChange = null`.
- **Never color-only meaning.** Confidence/severity always pairs color with a
  label or icon. All status colors meet WCAG contrast in both themes.
- **Charts and gauges carry a computed `contentDescription`** summarizing the
  data they draw.
- **Status changes are announced**: scan start/completion and reveal state use
  live regions or explicit announcements.
- Layouts survive 2× font scale: no fixed-dp text containers.

## 5. Privacy UX: say what we do, show what we protect

- **State the promise at the trust moment.** The first-run screen says,
  plainly, that scanning is 100% on-device and copies are deleted immediately —
  before asking for a folder.
- **Sensitive-data states are unmistakable.** While raw values are revealed,
  the screen says so persistently (banner, not a footer). Protections that act
  silently (auto re-mask, screenshot blocking) get one line of explanation
  where users encounter them.
- **Anything persisted is disclosed and controllable.** If we store scan
  history, folder bookmarks, or settings, Settings says what and why, and
  offers the off switch. Privacy-sensitive settings carry a subtitle
  explaining their consequence in one sentence.
- **Masked by default, everywhere, always** — exports, clipboard, widgets, and
  logs included. Raw `matchText` never leaves the reveal flow.

## 6. Writing UI text

- Copy matches scope: a button that scans the whole folder doesn't say "Scan
  this file". Confirmation dialogs disclose the full consequence, including
  side effects (e.g. "also clears the folder selection").
- One verb per concept, everywhere (Reset vs Clear vs Remove — pick one per
  action and keep it across trigger, title, and confirm button).
- Errors: plain language, name the thing that failed, suggest the next step,
  offer retry when retry can work.
- Counts and verdicts are specific ("3 new · 1 removed", "9 of 12 detectors")
  rather than generic ("updated", "done").

## 7. How we work

- **Feature parity with iOS is at the feature-surface level** (SPEC §5).
  Navigation idiom, component choices, and visual language are Android's own.
- **Pure logic stays out of composables** (organizers, filterers, stores) and
  gets JVM unit tests; UI stays a thin layer over `StateFlow`.
- New UI = new semantics: every PR touching UI states how TalkBack reads it
  and what the back gesture does.
- When a tenet here conflicts with matching iOS, the tenet wins; note the
  divergence in SPEC §5.
