# valleyside.dev

The website of Valleyside Electronics LLC, served at https://valleyside.dev (GitHub Pages today; moving to AWS S3 + CloudFront, see "Deploying").

The Lake Cumberland privacy policy and terms are generated from the app repo (`lake-cumberland/docs`) with `python build.py`; edit them there, not here.

- Plain static HTML with one shared `style.css`. No JavaScript is needed for content, and the site makes no third-party requests (no analytics, cookies or CDNs).
- `fonts/InterVariable.woff2` is Inter 4.1 (https://github.com/rsms/inter), SIL Open Font License 1.1; see `fonts/Inter-LICENSE.txt`.
- Brand: the Holler Moonrise mark from the Valleyside brand kit (2026-11-27). `brand/` holds the horizontal lockups used in the header and footer and `email-logo.png` (the email-signature logo, 440×96). The favicon set (`favicon.ico`, `favicon.svg`, `apple-touch-icon.png`, `android-chrome-*.png`, `site.webmanifest`) comes from the kit unchanged; `favicon-32.png` stays for old links. `logo.png` is the mark on an ink tile (used in the structured data).
- `og-image.png` (1200×630) is the social preview image: the lockup on an ink panel beside the owner's valley photo.
- `img/` holds web-size copies of the owner's own photos (approved set only, from the brand kit's `imagery/`). Colors and type follow the kit's `code/tokens.css`; headings ask for Archivo first, which is not self-hosted yet, so they render in Inter.
- `drafts/` holds unpublished pages and is in `.gitignore`. Nothing public links to it.

© 2026 Valleyside Electronics LLC. All rights reserved.
