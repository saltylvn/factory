# Design: the Atlas look

Full tokens and component recipes: Notion page "Design System: the Atlas look (reusable)". Use these unless a project's CLAUDE.md says otherwise.

- Supabase-inspired: neutral greys with no tint, 1px hairline borders, no shadows, one accent color per project, everything else grey. Ask me for the accent; do not reuse Atlas's green by default.
- Fonts, self-hosted woff2 via next/font/local: Inter (body, 400), Manrope (headings, 500, letter-spacing -0.015em), Source Code Pro (code, small uppercase labels, plain-text panels).
- Little bold: headings 500, body 400, buttons and labels 500. Avoid 700.
- Light tokens: canvas #fcfcfc, surface #ffffff, surface-2 #f4f4f4, line #e6e6e6, line-strong #d4d4d4, ink #171717, ink-2 #525252, ink-3 #6b6e7d.
- Dark tokens: canvas #141414, surface #1a1a1a, surface-2 #232323, line #2a2a2a, line-strong #3a3a3a, ink #ededed, ink-2 #a1a1a1, ink-3 #9a9dba. Dark follows the system setting; public images and demos are light.
- Status hues for badges only (light): orange #f76b15, red #e5484d, purple #8e4ec6, blue #0090ff, pink #d6409f, teal #12a594, indigo #3e63dd, grey #8d8d8d.
- Tokens are CSS variables on :root, mapped once in Tailwind's @theme inline; component classes (.card, .btn, .field, .pill, .chip, .eyebrow) in @layer components.
- Shape: cards 12px radius, buttons and inputs 8px, badges fully round. Text mostly text-sm and text-xs.
- Badges: hue at 13% fill, 35% border, text mixed 70% hue with ink (color-mix in oklab).
- Accessibility and mobile: visible 2px focus ring, 44px tap targets on touch, 16px inputs, AA contrast, respect prefers-reduced-motion. Motion is rare and small.
- Showcase images: same fonts and light tokens, 4:3 for LinkedIn, real screenshots only, label any sample or estimated number.
