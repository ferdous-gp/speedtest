# LibreSpeed, copied in

| | |
|---|---|
| Project | LibreSpeed, https://github.com/librespeed/speedtest |
| Version | v6.3.3 |
| Licence | GNU LGPL v3 or later, in `librespeed/LICENSE` |
| Copied | 2026-12-25, from the release archive of that tag |

`librespeed/` holds the release exactly as published. **Do not edit it.** Every file is
listed in `librespeed.sha256`, and `scripts/verify-vendor.sh` fails if one is changed,
missing or added. Our own page changes are made on a copy while the nginx image is
built (`docker/nginx/build-page.mjs`).

## Moving to a newer version

1. Replace `librespeed/` with the new release.
2. Make the list again, from the `vendor` folder:
   `find librespeed -type f | LC_ALL=C sort | tr '\n' '\0' | xargs -0 shasum -a 256 > librespeed.sha256`
3. Change the version here and in `versions.env`.
4. Run `bash scripts/check.sh`. The image build stops if text it needs to change has moved.
