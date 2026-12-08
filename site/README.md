# Scry's website

The static site for Scry: `public/`, served by a Cloudflare Worker with
static assets (`wrangler.jsonc`), deployed with `wrangler deploy`.
`CLAUDE.md` says how the page is put together and which parts come from
the rest of the repository.

To look at it locally:

```bash
python3 -m http.server 8765 --directory public --bind 127.0.0.1
```

or, built as it is deployed, with its links filled in from `site.env`:

```bash
wrangler dev
```
