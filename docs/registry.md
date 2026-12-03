# The estate's registry

Twelve images are made here, each upstream's with this tree's changes over it
([facts.md](facts.md)). The Pi runs Uptime Kuma's. The media VM runs Homarr's,
Tdarr's, Bazarr's, FlareSolverr's and Dispatcharr's. The apps VM runs
BentoPDF's, SearXNG's, changedetection.io's and IT-Tools'. The personal VM runs
Wallos's and the household job's. Until 2026-11-06 each host built its own at
every deploy, which needed npm's registry and GitHub to answer and, for
BentoPDF, minutes and 1.39 GB of the apps VM's disk (the review's F4). Now CI
builds each once, into this repository's packages on GHCR, private as the
repository is, and a host pulls it.

## How a host knows it has the right one

An image's reference is `ghcr.io/jadocee/estate/<name>:<tag>-<inputs>`,
where `<tag>` is the local tag, the upstream release, and `<inputs>` the first
twelve hex digits of a SHA-256 over its Dockerfile's directory, file by file,
its build arguments as the stacks resolve them from `.env`, and the platform it
runs on. `tools/images.sh` works it out the same way in CI and on the host,
so a host pulls only an image built from exactly the files it has and for its
own domain. For any other, it builds the image itself, as before, and tags
it with the reference it worked out, so the next run knows it is there. CI
publishes a reference once and never replaces it. The registry's path is
`ghcr.io/` and the repository's name in lower case, so it moved with the
repository's rename from `Jadocee/selfhost-gateway`, under whose name the
images before it were published. Nothing is published at the new path until
the next release.

```bash
../tools/images.sh .          # in a directory: pull each image made here, or build it
../tools/images.sh . --list   # each one's name and the reference its inputs give
```

`make build`, `make update` and setup's stack step call it. Where `tools/`
is not checked out, they build as before.

## What each side needs

- **CI** ([.github/workflows/images.yml](../.github/workflows/images.yml))
  publishes on a push to `main` alone, the merge of a pull request that CI
  checked, with the workflow's own token, and needs no secret. The hosts
  deploy `dev`, so between releases a host builds itself any image whose
  inputs `main` has not published. A pull request into `main` builds the same
  images with a token that reads packages and writes none, so it checks the
  patches and never becomes what the hosts pull. No other branch starts the
  workflow, since Actions minutes are counted. Homarr's and BentoPDF's images
  carry the household's origin, `https://mediahub.<DOMAIN>` and
  `https://pdf.<DOMAIN>`, so CI publishes those two only once the repository
  variable `ESTATE_DOMAIN` holds `DOMAIN` as the hosts' `.env` files have it.
  Until then those hosts build them.
- **Each host** pulls with `GHCR_USER` and `GHCR_TOKEN` in its `.env`: a
  classic personal access token with `read:packages` and no other scope.
  `tools/images.sh` hands it to `podman login` on stdin, and Podman keeps it
  in its auth file under `/run`, root's or the stack's account's, which a
  reboot empties, so each run logs in again. With none set, every
  image is built on the host, as before.

## What it does not do

It signs nothing. A keyless signature would publish this repository's identity
to a public transparency log, and a key would be one more secret that nothing on
the hosts verifies. What binds an image to its source is the reference: only CI
on `main` writes to the packages, and a reference names its inputs. A token that
can write packages, CI's or another, could still replace an image under its
reference, and a branch whose own copy of the workflow asked for
`packages: write` would get it, since a push runs the workflow file it carries.
Who may push a change to a workflow, the operator, Renovate's token and agent
sessions, and the packages' access, the repository's, are what guard that
([security-audit-2026-11-16.md](security-audit-2026-11-16.md), finding 3).
