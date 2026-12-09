# marketplace_app (Shopscroll)

A Flutter mobile marketplace/shopping app ("Shopscroll"), UI built from a Figma design file
("ShopScroll-UI"), buyer side only (no seller flows yet).

## Stack

- **Language / Runtime**: Dart, Flutter SDK ^3.12.2
- **Framework**: Flutter (Material 3, `useMaterial3: true`)
- **Key dependencies**: `flutter_riverpod` (state, v3), `go_router` (routing), `cached_network_image`, `video_player` + `chewie` (for the planned reels feature)
- **Package manager**: `flutter pub` (pub)

## Build approach

<TBD, set by /scope>

## Commands

The repo is a Dart workspace (root `pubspec.yaml`: `apps/buyer` and `packages/shared`). Install and analyze from
the root, run and test from the package folder. The root has no `lib/`, so `flutter run` there fails with
"Entrypoint file not found".

```bash
# Install (root, resolves both packages)
flutter pub get

# Dev / run: the buyer app is the only app. Needs --dart-define-from-file=env.json
# (see apps/buyer/.env.example) or Supabase/Clerk stay unconfigured and the app
# silently falls back to mock data and ComingSoonScreen placeholders (e.g. the
# Profile tab looks empty).
cd apps/buyer && flutter run --dart-define-from-file=env.json

# Build
cd apps/buyer && flutter build <ios|apk|...> --dart-define-from-file=env.json

# Analyze (root, covers every package)
flutter analyze

# Test (run each package from its own folder)
cd apps/buyer && flutter test
cd packages/shared && flutter test

# Edge Function tests (supabase/functions/_shared)
deno test supabase/functions/_shared/
```

## Specs

Stored in `docs/specs/`. A standalone decision is one file, `docs/specs/NNNN-title.md` (e.g. 0001,
0002); a decision with its own rationale/verify docs is a directory, `docs/specs/NNNN-title/index.md`
   https://www.nngroup.com/articles/ 
governs which feature.

## Rules

- Two backends coexist: without `--dart-define` config, all data comes from `lib/data/mock/*` through `lib/data/providers/*` (Riverpod `FutureProvider`/`FutureProvider.family` with an artificial delay, `network_delay.dart`, 300ms, to simulate a real `GET` round trip); once `SupabaseConfig.isConfigured` (see `apps/buyer/lib/core/auth/AGENTS.md`), the same providers read through `lib/data/repositories/` instead (see `apps/buyer/lib/data/repositories/AGENTS.md`), which reaches the real Supabase backend (see `supabase/AGENTS.md`). Doc comments on each provider name the REST endpoint it stands in for (e.g. "as if fetched from `GET /products`") — keep that convention for new providers.
- One app, one login, one Supabase project and one Clerk instance (specs 0012, 0014): one account per person, sellers are `role = 'seller'` on their profile, set only on the server (`approve_seller_application`, `claim_seller_application`, or the open `become_seller()`). Never send `role` from a client write. The login's Buyer or Store owner choice picks the area, and the store area (`/store`) is only for sellers (see `apps/buyer/lib/core/area/AGENTS.md`). There is no separate seller app.
- Models (`lib/data/models/*`) carry `fromJson`/`toJson`/`copyWith` even though nothing is serialized yet, so they're ready for a real API later.
- Design tokens live in `lib/core/theme/app_theme.dart` (`AppColors`, `AppTypography`, `AppSpacing`, `AppRadius`), sourced from the Figma file's variable collection. Never write a literal `Color(0x...)` or raw size value in a screen/widget; use the tokens.
- Money text comes from `Money.format` (`packages/shared/lib/models/money.dart`), which adds thousands commas (`478,458.000 TND`). Never parse its output back into a number; send amounts with `Money.toWire` and read typed ones with `Money.tryParse`.
- Screens and widgets document the Figma node they reproduce (e.g. "Figma node 791:7454") and explain any deviation from the source design in a doc comment above the widget. Follow this when adding new UI.
- Feature code lives under `lib/features/<feature>/`: `catalog` (home + product detail), `discover`, `reels`, `profile` (see `apps/buyer/lib/features/profile/AGENTS.md`), `search` (see `apps/buyer/lib/features/search/AGENTS.md`), and `onboarding` (see `apps/buyer/lib/features/onboarding/AGENTS.md`) are built out; `cart` (see `apps/buyer/lib/features/cart/AGENTS.md`) is built out; `seller_activity` (see `apps/buyer/lib/features/seller_activity/AGENTS.md`) is built out; `activity` has no directory yet, still a nav placeholder.
- Routing is centralized in `lib/core/router/app_router.dart` (`go_router`) — read that file for the current route list rather than relying on one enumerated here, it grows with every feature.
- Shared, reusable UI lives in `lib/shared/widgets/`; screen-only one-off widgets stay private (`_Prefixed`) inside the screen file.
- Widget tests wrap the widget under test in `MaterialApp(theme: AppTheme.light, home: Scaffold(...))` for realistic styling. When a widget depends on a mock provider's artificial delay, `pump()` past `mockNetworkDelay` rather than `pumpAndSettle()`, which never settles against animating spinners or network images.
- Test files mirror the `lib/` path they cover under `test/` (e.g. `lib/shared/widgets/product_card.dart` → `test/shared/widgets/product_card_test.dart`).
- Most icons render via `AppIcon` (`lib/shared/widgets/app_icon.dart`), mapping a Figma glyph to the semantically closest Material icon rather than embedding a short-lived Figma asset URL. A real brand mark with no Material equivalent (e.g. the Google/Apple OAuth button logos) is the exception: download and commit the actual asset under `assets/icons/` instead.

## Agent skills

- [supabase](.agents/skills/supabase/): `supabase/agent-skills`, Supabase products/CLI/client-library conventions; load for any Supabase-touching task
- [supabase-postgres-best-practices](.agents/skills/supabase-postgres-best-practices/): `supabase/agent-skills`, Postgres schema/query/RLS/migration best practices; load before writing or changing anything in `supabase/`
MCP servers: Figma (connected)
Declined: further Agent Skill / MCP discovery search

## Context files

<!-- Nested AGENTS.md files are listed here as they are created -->
- [apps/buyer/lib/data/repositories/AGENTS.md](apps/buyer/lib/data/repositories/AGENTS.md): the mock/Supabase repository pattern backing `lib/data/providers/*`
- [apps/buyer/lib/core/auth/AGENTS.md](apps/buyer/lib/core/auth/AGENTS.md): the anonymous/Clerk dual Supabase-client switch and its configuration
- [supabase/AGENTS.md](supabase/AGENTS.md): the one backend both apps share (spec 0012): schema, migrations, seller role rules, Edge Functions, SQL checks
- [apps/buyer/lib/features/onboarding/AGENTS.md](apps/buyer/lib/features/onboarding/AGENTS.md): the first-launch welcome screen and the redesigned sign up flow (name, phone or email, code verification, interests, notifications)
- [apps/buyer/lib/features/profile/AGENTS.md](apps/buyer/lib/features/profile/AGENTS.md): the real Profile tab (signed-in page, anonymous view, edit profile)
- [apps/buyer/lib/features/search/AGENTS.md](apps/buyer/lib/features/search/AGENTS.md): the on device search screen opened from Home and Discover (suggestions, stores tab, results)
- [apps/buyer/lib/core/area/AGENTS.md](apps/buyer/lib/core/area/AGENTS.md): the buyer and store areas, the seller check, the notice after Log in, and the seller claim
- [apps/buyer/lib/features/seller_application/AGENTS.md](apps/buyer/lib/features/seller_application/AGENTS.md): the seller application screen and wizard, including the visitor path from "Apply now"
- [apps/buyer/lib/features/cart/AGENTS.md](apps/buyer/lib/features/cart/AGENTS.md): the cart screen at `/cart`, the shared add to cart helper, and the optimistic cart notifier rules
- [apps/buyer/lib/features/reports/AGENTS.md](apps/buyer/lib/features/reports/AGENTS.md): buyer problem reports (form, My reports, details, receipt icon)
- [apps/buyer/lib/features/chat/AGENTS.md](apps/buyer/lib/features/chat/AGENTS.md): buyer chat with a store, the thread screen, the optimistic send rules and the Log in return path
- [apps/buyer/lib/features/seller_activity/AGENTS.md](apps/buyer/lib/features/seller_activity/AGENTS.md): the seller's Activity area at `/store/activity` (Orders, Earnings, Reports, both detail pages, Resolve)

_Drafted by /audit from the repo, worth a quick human pass. Edit freely: once a line stops matching this draft, later runs treat it as curated and will flag rather than overwrite it._
`