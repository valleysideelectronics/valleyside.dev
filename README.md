# valleyside.dev

The website of Valleyside Electronics LLC, served at https://valleyside.dev (moving from GitHub Pages to AWS S3 + CloudFront; see "Deploying").

The Lake Cumberland privacy policy and terms are generated from the app repo (`lake-cumberland/docs`) with `python build.py`; edit them there, not here.

- Plain static HTML with one shared `style.css`. No JavaScript is needed for content, and the site makes no third-party requests (no analytics, cookies or CDNs).
- `fonts/InterVariable.woff2` is Inter 4.1 (https://github.com/rsms/inter), SIL Open Font License 1.1; see `fonts/Inter-LICENSE.txt`.
- Brand: the Holler Moonrise mark from the Valleyside brand kit (2026-11-27). `brand/` holds the horizontal lockups used in the header and footer `email-logo.png` (the email-signature logo, 440×96) and `email-logo-reverse.png` (480×93, the light-on-dark header logo the branded client emails load from this URL; source: the brand kit's `email/assets/`). The favicon set (`favicon.ico`, `favicon.svg`, `apple-touch-icon.png`, `android-chrome-*.png`, `site.webmanifest`) comes from the kit unchanged; `favicon-32.png` stays for old links. `logo.png` is the mark on an ink tile (used in the structured data).
- `og-image.png` (1200×630) is the social preview image: the lockup on an ink panel beside the owner's valley photo.
- `img/` holds web-size copies of the owner's own photos (approved set only, from the brand kit's `imagery/`). Colors and type follow the kit's `code/tokens.css`; headings ask for Archivo first, which is not self-hosted yet, so they render in Inter.
- `drafts/` holds unpublished pages and is in `.gitignore`. Nothing public links to it.

## Deploying

The site moves from GitHub Pages to AWS: a private S3 bucket behind CloudFront in the Valleyside member account
`valleyside-web` (CLI profile `valleyside-web`, us-east-1). Everything is in `infra/site.yaml` (stack
`valleyside-dev-site`); `infra/deploy.ps1` has the one-time steps and `infra/test-site.sh` checks every page.

- **Normal deploys:** merge to `main`. `.github/workflows/deploy-aws.yml` signs in to AWS with GitHub OIDC (role
  `valleyside-dev-github-deploy`, `main` only, write access to this one bucket and one distribution, nothing else), syncs
  the tracked files to S3 and invalidates CloudFront. Repo secret `AWS_DEPLOY_ROLE_ARN` (a secret so the account id is
  masked in the public logs); repo variables `AWS_SITE_BUCKET`, `AWS_CF_DISTRIBUTION_ID`. The role trusts GitHub's
  immutable OIDC subject for this repo (`repo:owner@id/repo@id:ref:refs/heads/main`), not the plain repo name.
- **No visitor logs:** S3 server access logging and CloudFront logging are off on purpose, because `privacy/` says we keep
  none. Don't turn them on without changing that page first.
- **DNS** stays at Namecheap BasicDNS (email forwarding needs it). Only the apex and `www` records point at CloudFront.
  Never touch the nameservers, the MX/SPF records or the `demo` CNAME (demo.valleyside.dev stays on GitHub Pages).
  The two `_….acm-validations.aws` CNAMEs stay forever so ACM can renew the certificate.
- **Certificate gotcha:** while `www` is a CNAME to `*.github.io`, ACM can't issue for it (GitHub's CAA records exclude
  Amazon: `CAA_ERROR`). Point `www` at `valleyside.dev.` first; GitHub's own certificate already covers `www`.
- **Rollback to GitHub Pages:** at Namecheap, set the apex back to the four A records `185.199.108.153`,
  `185.199.109.153`, `185.199.110.153`, `185.199.111.153` (remove the ALIAS) and `www` back to a CNAME for
  `valleysideelectronics.github.io.`, and revert the "Hosting" paragraph in `privacy/index.html` to the GitHub Pages
  wording (it says AWS now). Keep the `CNAME` file and GitHub Pages settings until AWS has run cleanly for a while.
  GitHub's Let's Encrypt certificate for valleyside.dev expires 2027-02-25 and GitHub can't renew it while DNS points at
  AWS, so a rollback after that date means an HTTPS gap until GitHub issues a new one (usually under an hour).
  A bad deploy on AWS can also be undone by restoring the previous object versions (the bucket is versioned; old versions
  are kept 90 days) and invalidating `/*`.
- **Unlisted client agreements** live at `/a/<random token>/` (`index.html` + `agreement.pdf`), linked from the
  sign-up email (Stripe's checkout checkbox links to `/terms/`). They are **never committed here** (this repo is public): `infra/publish-agreement.py` builds
  the web copy from the agreement in the LLC records folder (internal notes and "Draft" removed, `noindex`), prints its
  PDF, uploads both to the bucket and saves the published copies and the link next to the agreement. The deploy
  workflow leaves `a/` alone, `robots.txt` disallows `/a/`, and nothing on the site links there. Anyone with a link can
  open it. `/terms/` is the account-level terms page Stripe asks for.
- **Cost:** a $5/month AWS budget emails the business address at 80% actual and 100% forecast.

© 2026 Valleyside Electronics LLC. All rights reserved.
