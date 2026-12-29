# AniList integration checks

Shiori uses the [AniList GraphQL API](https://docs.anilist.co/) directly. It keeps playback, source browsing and the local library available without a connected account. A username gives read-only access to public pages. A viewer token is required for editing, even when a connected public username matches the profile.

## Reproduce the compatibility check

Branch pushes that change API code, fixtures, AniList tests or verification tooling run the check. It can also be dispatched manually once the workflow is on the default branch.

Use the Flutter version in the [compatibility workflow](../../.github/workflows/anilist.yml) and the locked UI commit. Run these commands from the application root in Bash with Python 3.10 or later.

```bash
set -euo pipefail
flutter pub get --enforce-lockfile
work=$(mktemp -d)
python3 -m venv "$work/venv"
python="$work/venv/bin/python"
"$python" -m pip install graphql-core==3.2.6
export SHIORI_ANILIST_CONTRACTS="$work/fixtures"
mkdir "$SHIORI_ANILIST_CONTRACTS"
flutter test --no-pub --reporter expanded test/anilist*_test.dart
"$python" tool/anilist/verify.py --fetch "$work/anilist.json" "$SHIORI_ANILIST_CONTRACTS"
```

Only the mock transport captures operations. The fixture contains the GraphQL document and synthetic variables. Never use real personal data in tests. The schema request is a single public introspection. All operations and variable values are checked locally with GraphQL Core. The schema artifact retained by Actions contains type definitions only.

To recheck without network access, use a recent downloaded schema and a fresh fixture directory. A JSON introspection result or a GraphQL schema in SDL format works.

```bash
"$python" tool/anilist/verify.py --schema "$work/anilist.json" "$SHIORI_ANILIST_CONTRACTS"
```

Run `dart run tool/anilist/public.dart` to exercise the production read path. It checks a title and credits, the current season shown to guests, the public schedule, the title’s reviews, a public author profile and aggregate statistics. The command caps traffic at six spaced requests and does not accept credentials. Public availability can change. Check the status, account visibility and [rate limits](https://docs.anilist.co/guide/rate-limiting) before diagnosing a schema failure.

## Write safety

Ordinary reads can share an in-flight request with the same document, variables and credentials. A preflight read starts a separate request. Overlapping editors cannot update the same settings, post, review or favorite order concurrently in one client. Per-title saves also share the playback progress queue. Private edits explicitly retain their visibility. The editor only sends a public override if the user requests that change.

If a server response is ambiguous, review the online state before submitting again. Another client can still change a field between checking and saving because AniList has no conditional version argument.

## What still needs an authorized test account

Schema validation covers field names, variable types and enum values. It cannot prove that AniList will accept a particular edit or that a server-side visibility rule has the intended effect. Check writes only with a dedicated test account and consent from any message recipient.

- Preview a Markdown bio, save and check the raw text on reopening. Change the same field on another device and review the conflict. Verify a rejected field leaves a draft.
- Use an existing private list entry, save a note, and confirm progress and privacy on the website. Try creation and reordering only with disposable groups and favorites. Confirm the native score scale and the order of advanced scores.
- Verify private messages on the sender and recipient accounts. Switch viewers while composing and while viewing remote images. Confirm local input and private content disappear. Opening alert settings should leave the unread count unchanged.
- Keep the preflight read immediately before writes that replace arrays. The API offers no atomic compare-and-swap. Do not replay a mutation after a timeout without first reconciling the result.
- Test both public and private visibility. The activity calendar requests the legacy `stats.activityHistory` field separately so a failure there cannot hide list statistics.

## References

- [Official mutation reference](https://github.com/AniList/docs/blob/master/docs/reference/mutation.md) and [query reference](https://github.com/AniList/docs/blob/master/docs/reference/query.md). Check the current public schema as well. For example, the documented `MediaListCollection.perChunk` limit is 500 and is not expressed in the GraphQL `Int` type.
- [AniList authentication](https://docs.anilist.co/guide/auth/implicit) and [terms of use](https://docs.anilist.co/guide/terms-of-use).
- [AL-chan’s account options](https://github.com/zend10/AL-chan/blob/3724c006be943382281f509faa01006189f7891b/app/src/main/graphql/UpdateUserMutation.graphql), [Otraku’s settings model](https://github.com/lotusprey/otraku/blob/989e543ac494e55119c97ffc4a2e28ad747a6c23/lib/feature/settings/settings_model.dart) and [AniHyou’s favorites editor](https://github.com/axiel7/AniHyou-android/blob/6e95411ba089f6c004214062eef4a441f7fda63b/feature/profile/src/main/java/com/axiel7/anihyou/feature/profile/favorites/reorder/ReorderFavoritesViewModel.kt) informed the interaction design. Shiori uses its own models, widgets and transport.
