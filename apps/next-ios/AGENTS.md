# Zine Next

This standalone iOS prototype is for work Erik explicitly requests in
`apps/next-ios`. The supported Zine iOS app lives in `apps/ios`.

- Own target `ZineNext`, bundle `app.zine.next`, product `Zine Next`.
- No runtime implementation imports, packages, auth, or persistence from the
  existing clients or services. Local fixtures model the primary `apps/api`
  `/v1` contract without authenticated requests. A build-time fixture validator
  may read the API's response schemas.
- Bundled sample metadata and artwork may come from the existing local Zine dev
  snapshot, as Erik requested. Import no account state, credentials, or backend
  dependencies. Do not provision production data for this app.
- Use SwiftUI, semantic `NextTheme` roles, Dynamic Type, and native navigation.
- Primary design target: open iPhone Duo in landscape. Preserve the pinned
  Home/Podcasts/Articles/Videos/Posts strip; only it accepts horizontal scrubbing.
  Use one icon + one label per filter, floating native glass over the content.
  Main content scrolls vertically as one page, without a persistent two-column
  split. Selection changes emit one haptic tick.
- Build with Xcode 27.1 or newer. Default Xcode on this host may be older.
- Generate the independent project with `xcodegen generate --spec apps/next-ios/project.yml`.
- For prototype changes, build and test this independent project.
- Live gesture claims require direct computer-use interaction. Render tests prove
  composition only. Physical haptic feel requires Erik’s phone.
