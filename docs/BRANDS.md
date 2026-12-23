# Brands

Viewer and Studio are built once per brand, and each build knows only its own. Admin is one app for every brand. The
contract is the wiki page AUN-TENANTS (sections 2, 3.5 and 6). Al Ummah Now is the brand `default`.

## Where the values are

| File | Holds |
|---|---|
| `brands/brands.json`, `brands.schema.json` | The platform's list: names, hosts, app IDs, URL schemes. A copy of `packages/tenancy` at the commit in `brands.lock`; never edit it here. |
| `brands/<id>/apple.json` | What only these apps need: home-screen names, OAuth clients, theme, App Clip accent, store folder, the name's grammatical gender in Arabic. |
| `brands/<id>/assets/` | The icons and App Clip art, one catalog per target. |
| `brands/<id>/{QA,Prod}.xcconfig`, `Brand.json` | Generated. `Brand.json` ships in the app and becomes `AppBrand.current`. |
| `brands/AdminBrands.json` | Generated: the brands staff can open in Admin. |
| `Configs/*.xcconfig` | What all brands share per environment. |

`brands/testbrand` is made up. It has its own `brands.json`, is not on the platform's list, and is never released. CI
compiles it and fails when the result has another brand's name, domain or app ID.

## Commands

```sh
make generate                     # the project for Al Ummah Now
make generate BRAND=testbrand     # the project for another brand
make brands                       # after changing brands.json or an apple.json: write the generated files
make check-brands                 # generated files are current; nothing is hard-coded
scripts/brands.py sync            # copy brands.json again after changing the commit in brands.lock
scripts/ci.sh brand testbrand     # compile a brand's six apps and check them; then run `make generate` again
```

## Copy

Strings say `{brand}`. Arabic joins «لـ», «بـ», «كـ» and «و» to the next word, which breaks with a name that starts
with «الـ» or is in Latin letters, so the check refuses a letter joined to `{brand}`. Use a separate word («في»,
«على», «من») or put a noun first («تطبيق {brand}»). When a verb or adjective agrees with the name, write the feminine
form under the key and the masculine one under `<key>.masculine`; `arabicGender` picks.

## Adding a brand

1. Add it to `packages/tenancy/brands.json` in the AlUmmahNow repository, set the new commit in `brands.lock`, and run
   `scripts/brands.py sync`.
2. Add `brands/<id>/apple.json`, `assets/` and the store listing folder it names. Copy the shape from `testbrand`.
3. Run `make brands`, `make check-brands`, then `scripts/ci.sh brand <id>`.
4. Do the Apple account work below. The release workflow builds `default` only until a second brand needs it;
   `scripts/release.sh` takes the brand from `AUN_BRAND`.

## What a new brand needs from the Apple account

- App IDs for the six apps and their `.qa` versions, as listed in `brands.json`. Associated Domains on all but Apple
  TV; Push Notifications on the iPhone viewer and both Studio apps; App Attest on iPhone Studio. The App Clip belongs to
  the iPhone viewer and its ID starts with the viewer's, so its QA ID ends in `.qa.clip`, not `.clip.qa`. Studio's widgets are the same
  (`<Studio's ID>.widgets`, `….qa.widgets`, on iPhone and on Mac), and on iPhone they need the App Group `group.<Studio's
  ID>` on both IDs (`docs/RELEASING.md`, Studio's widgets).
- App Store Connect records for the viewer (iPhone and iPad, Apple TV, Mac) and Studio, with TestFlight groups, App
  Privacy and age-rating answers, and the brand's own listing and screenshots. App Review can refuse an app that looks
  like a copy of another (guideline 4.3), so it needs its own content and art.
- Signing: the same team's distribution certificate works; profiles are made per app ID. If the brand
  belongs to another organization, Apple may require that organization's own account (guideline 4.2.6).
- `apple-app-site-association` on the brand's site, short-link and sign-in domains with the Team ID and its app IDs.
- OAuth clients on the brand's own sign-in, with the IDs in `apple.json`.

## Admin

`AdminWorkspace` keeps one sign-in, cache and settings store per brand and remembers the last one opened. Al Ummah
Now's keep the places they had. The brand chooser is not drawn yet, so nothing new is visible. A push opens the right
brand when its payload has `tenant`; a push without it is Al Ummah Now's.

## Core and tenants

Sign-in, the API client, telemetry and the downloads store are created for the app's brand (`Tenant(environment:)` in
`Packages/AUNCoreKit/Sources/AUNCoreKit/BrandTenant.swift`). Core keeps Al Ummah Now's files and Keychain keys where they
always were and puts another brand's under `aun-tenants/<id>/`, so every brand passes the same paths and Keychain
service. A token, stored session or host of another brand is refused (`wrong_tenant`). A brand other than `default`
needs the `tenant_id` claim in its tokens.

`CORE_HOSTS` and the end of `PLATFORM_CODE` in `scripts/brands.py` list Al Ummah Now hosts and documentation that
Core still carries for its older, Al Ummah Now-only functions. Remove them once a Core release drops those.
