#!/usr/bin/env python3
"""Publish a client agreement at an unlisted URL: https://valleyside.dev/a/<token>/ (+ agreement.pdf).

The agreements never go in this repo (it's public). This script reads the built agreement HTML from the
LLC records folder, makes the web copy, prints its PDF with headless Chrome, and uploads both straight to
the site bucket. The deploy workflow leaves a/ alone.

Web copy = the agreement exactly as built, except:
  - the internal "Notes for Austin" block and all HTML comments are removed;
  - "Draft"/"DRAFT" is dropped from the title, header band and footer;
  - <meta name="robots" content="noindex,nofollow,noarchive"> and <meta name="referrer" content="no-referrer"> are added;
  - embedded woff2 fonts are moved to sibling files (the site's CSP allows fonts from the site only).
The PDF is printed from the same copy (the template's own print styles), so the page and the PDF match.

  python infra/publish-agreement.py --html "<agreement.html>" --record-dir "<client folder>" [--token <existing>] [--dry-run]

Needs: AWS CLI profile valleyside-web, Node 22+, Chrome. Prints the URL; writes the published copies and
the link to --record-dir. Never prints credentials.
"""
import argparse, base64, json, os, re, secrets, subprocess, sys, tempfile
from pathlib import Path

PROFILE, REGION, STACK = 'valleyside-web', 'us-east-1', 'valleyside-dev-site'
HERE = Path(__file__).resolve().parent


def aws(*args, capture=True):
    r = subprocess.run(['aws', *args, '--profile', PROFILE, '--region', REGION], capture_output=capture, text=True)
    if r.returncode:
        sys.exit(f'aws {args[0]} {args[1]} failed: {r.stderr.strip()[:300]}')
    return r.stdout.strip()


def stack_output(key):
    return aws('cloudformation', 'describe-stacks', '--stack-name', STACK, '--query',
               f"Stacks[0].Outputs[?OutputKey=='{key}'].OutputValue", '--output', 'text')


def clean(html):
    start = html.index('<!-- Notes for Austin')
    end = html.index('<div class="sheet">')
    html = html[:start] + html[end:]
    html = re.sub(r'<!--.*?-->\n?', '', html, flags=re.S)
    html = re.sub(r'<style>.*?</style>', lambda m: re.sub(r'/\*.*?\*/', '', m.group(0), flags=re.S), html, flags=re.S)
    html = re.sub(r'\s*\(DRAFT\)', '', html)
    html = html.replace('<b>Draft · November 2026</b>', '<b>November 2026</b>')
    html = re.sub(r'>Draft rev (\d+)', r'>Rev \1', html)
    html = html.replace('<meta charset="utf-8">', '<meta charset="utf-8">\n<meta name="robots" content="noindex,nofollow,noarchive">\n<meta name="referrer" content="no-referrer">', 1)
    text = re.sub(r'<style.*?</style>|<svg.*?</svg>|<[^>]+>', ' ', html, flags=re.S)
    for bad in ('Notes for Austin', 'draft', 'build.py', '.yaml'):
        if bad.lower() in text.lower():
            sys.exit(f'web copy still contains {bad!r}')
    if 'notes for austin' in html.lower():
        sys.exit('page source still contains "Notes for Austin"')
    if 'noindex' not in html:
        sys.exit('noindex meta missing')
    return html


def city_only(html):
    """Web/PDF copy for the unlisted link: street lines become city, state and ZIP, and client email
    addresses are dropped (support@valleyside.dev stays). Terms, parties, prices and signatures are unchanged."""
    html, n_addr = re.subn(r'\b\d+ [A-Za-z0-9 .]+?, ([A-Za-z .]+, [A-Z]{2} \d{5})\b', r'\1', html)
    html, n_mail = re.subn(r' · [A-Za-z0-9._%+-]+@(?!valleyside\.dev\b)[A-Za-z0-9.-]+\.[a-z]{2,}', '', html)
    text = re.sub(r'<style.*?</style>|<svg.*?</svg>|<[^>]+>', ' ', html, flags=re.S)
    if re.search(r'\b\d+ [A-Z][A-Za-z ]+ (Rd|Road|St|Street|Ave|Avenue|Dr|Drive|Ln|Lane|Hwy|Pike|Blvd)\b', text):
        sys.exit('a street address is left')
    left = [m for m in re.findall(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-z]{2,}', text) if not m.endswith('@valleyside.dev')]
    if left:
        sys.exit(f'non-Valleyside email left: {left}')
    print(f'city-only: {n_addr} street lines, {n_mail} client emails removed', file=sys.stderr)
    return html


def split_fonts(html):
    fonts = {}
    def repl(m):
        name = f'font{len(fonts) + 1}.woff2'
        fonts[name] = base64.b64decode(m.group(1))
        return f'url({name})'
    html = re.sub(r'url\(data:font/woff2;base64,([A-Za-z0-9+/=]+)\)', repl, html)
    if 'data:font' in html:
        sys.exit('a non-woff2 embedded font is left')
    return html, fonts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--html', required=True)
    ap.add_argument('--record-dir', required=True)
    ap.add_argument('--token', help='reuse an existing token (republish); default: new random token')
    ap.add_argument('--dry-run', action='store_true', help='build the copies, upload nothing')
    ap.add_argument('--city-only', action='store_true',
                    help='show city/state/ZIP instead of street addresses and drop client emails (web copy + PDF)')
    a = ap.parse_args()

    src = Path(a.html)
    token = a.token or secrets.token_urlsafe(24)  # 32 url-safe characters
    if not re.fullmatch(r'[A-Za-z0-9_-]{24,}', token):
        sys.exit('token must be 24+ url-safe characters')
    printable = clean(src.read_text(encoding='utf-8'))
    if a.city_only:
        printable = city_only(printable)
    web, fonts = split_fonts(printable)

    work = Path(tempfile.mkdtemp(prefix='agreement-'))
    (work / 'print.html').write_text(printable, encoding='utf-8')
    (work / 'index.html').write_text(web, encoding='utf-8')
    for name, data in fonts.items():
        (work / name).write_bytes(data)
    subprocess.run(['node', str(HERE / 'print-pdf.mjs'), str(work / 'print.html'), str(work / 'agreement.pdf')], check=True)

    # Records: what the client sees, kept with the client's files (LLC records rule).
    rec = Path(a.record_dir)
    stem = re.sub(r'\s*DRAFT\s*', ' ', src.stem).replace('  ', ' ').strip()
    (rec / f'{stem} (as published, web copy).html').write_text(printable, encoding='utf-8')
    (rec / f'{stem} (as published).pdf').write_bytes((work / 'agreement.pdf').read_bytes())
    url = f'https://valleyside.dev/a/{token}/'
    if a.dry_run:
        print(json.dumps({'dry_run': True, 'work': str(work), 'fonts': list(fonts), 'url': url}))
        return

    bucket, dist = stack_output('BucketName'), stack_output('DistributionId')
    prefix = f's3://{bucket}/a/{token}'
    aws('s3', 'cp', str(work / 'index.html'), f'{prefix}/index.html', '--content-type', 'text/html; charset=utf-8',
        '--cache-control', 'no-cache', '--only-show-errors')
    aws('s3', 'cp', str(work / 'agreement.pdf'), f'{prefix}/agreement.pdf', '--content-type', 'application/pdf',
        '--cache-control', 'no-cache', '--only-show-errors')
    for name in fonts:
        aws('s3', 'cp', str(work / name), f'{prefix}/{name}', '--content-type', 'font/woff2',
            '--cache-control', 'public, max-age=2592000', '--only-show-errors')
    aws('cloudfront', 'create-invalidation', '--distribution-id', dist, '--paths', f'/a/{token}/*')

    (rec / f'{stem} - unlisted web link.txt').write_text(
        f'Published {src.name}\nWeb copy: {url}\nPDF:      {url}agreement.pdf\n'
        'Unlisted: noindex, robots.txt Disallow: /a/, not linked anywhere. Anyone with the link can open it.\n'
        + ('City-only copy: street addresses and client emails are not shown at this link (the full-address PDF stays in this folder).\n' if a.city_only else '')
        + f'Republish the same link: python infra/publish-agreement.py --html "<new html>" --record-dir "<folder>" --token {token}'
        + (' --city-only' if a.city_only else '') + '\n',
        encoding='utf-8')
    print(json.dumps({'url': url, 'pdf': url + 'agreement.pdf', 'fonts': list(fonts)}))


if __name__ == '__main__':
    main()
