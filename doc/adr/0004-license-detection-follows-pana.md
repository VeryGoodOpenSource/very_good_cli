# 4. License detection follows pana

## Context

`packages check licenses` reports the license of each dependency. pub.dev
detects licenses with [pana](https://github.com/dart-lang/pana), and users
expect the CLI to agree with it.

## Decision

- Licenses are detected with pana's own detector, imported from
  `package:pana/src/license_detection/license_detector.dart`.
- The detection threshold, 0.95, matches
  [pana's default](https://github.com/dart-lang/pana/blob/b598d45051ba4e028e9021c2aeb9c04e4335de76/lib/src/license.dart#L48).
- The `spdx_license` brick downloads the SPDX license list from the
  [same source as pana](https://github.com/dart-lang/pana/blob/master/third_party/spdx/update_licenses.dart),
  and reads only `license-list-data-main/json/details`, the path pana uses.

## Consequences

- The threshold and the SPDX source have to follow pana when it changes them.
