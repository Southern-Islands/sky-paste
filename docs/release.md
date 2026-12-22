# Draft a Sky Paste release

**Release on hold pending native readiness and owner approval.** This guide
does not authorize a merge, tag push, environment approval or publication.

## Owner setup

Restrict `v*` tag creation to the release operator and block updates and deletion.
Create the `release` environment with a **tag** deployment rule for `v*` and a
required reviewer who can approve the protected signing job. Allow only the
separate draft job's built-in token `contents: write`. No personal GitHub token
is needed in Actions. Each build, signing and draft job uses a fresh `xcode-27`
runner. Its architecture is the one shipped.

Set these **environment secrets only**, never repository-wide or in PR jobs.

- `DEVELOPER_ID_P12_BASE64` is a base64-encoded .p12 containing one valid Developer ID
  Application certificate and its private key. `DEVELOPER_ID_PASSWORD` is its export password.
- Use an App Store Connect **team** API key authorized for notarization on the signing
  team. Set `ASC_KEY_BASE64` to the base64-encoded .p8, `ASC_KEY_ID` to its key ID and
  `ASC_ISSUER_ID` to the issuer UUID. Individual keys cannot use this issuer option.

Set repository variable `SYMBOLS_CERT_PEM` to the owner's public RSA encryption
certificate so both isolated jobs can encrypt with it. Keep the decryption key
offline. The final symbols artifact contains separate encrypted signed-app and
dSYM envelopes; retrieve and decrypt both privately before artifact expiry.

## Hand off the feature PR to public main

Review the feature branch diff and PR checks. The proposed first release is
0.1.0 (build 1). For the next version, update `CFBundleShortVersionString`
(`X.Y.Z`) and increment `CFBundleVersion` in [Info.plist](../Info.plist).
Include the version and README changes in the PR and prepare matching notes.

After an authorized merge, record the resulting full commit SHA on public
`main` as `sha`. A squash or rebase can change the PR SHA. In an up-to-date
public checkout, confirm `origin` and the GitHub CLI point to the same
repository. Verify the workflow, build inputs, docs and version at that SHA.
Leave the earlier source preview untagged.

```bash
git merge-base --is-ancestor "$sha" origin/main && git show "${sha}:Info.plist"
gh run list --workflow ci.yml --branch main --event push --commit "$sha"
```

**Automated checks.** Require a successful **main push** run for that exact
SHA, even if PR checks passed. Stop if the commit check fails or the run is
missing, pending or unsuccessful. [CI](../CI.md#what-runs) covers lint,
builds and automated tests.

The tag workflow builds without an environment or release credentials, verifies
the app and dSYM UUIDs match, and encrypts the dSYM before upload. Its immutable
one-attempt handoff contains only the unsigned app, source SHA, manifest and
digest. The protected signing job has no checkout: it validates the digest,
source, exact bundle layout, bundle identity, architecture and UUID presence before exposing signing
credentials. A third fresh job receives only the signed DMG and the
least-privilege token needed to create the draft.

The unsigned app and signed DMG are downloadable Actions artifacts for one
day. Anyone with repository read access can download them during that time,
even while the release is a draft. If the binaries must stay private until
publication, stop before pushing the tag.

**Native readiness.** Record the signed build tested, observed results and
gaps for owner review. Automatic paste across apps, Keychain access after
upgrade and system backup recovery remain unverified. Document the Copy Only
fallback (Return, then ⌘V). Obtain explicit permission before launching or
using the real clipboard, history or keys. Keep the hold until the owner
confirms native readiness.

## Check for an unused tag and request approval

Set `tag` to `v` plus the approved SHA's short version (for example, `v0.1.0`).
With access to drafts, check local and remote tags and all releases.

```bash
git tag --list "$tag"
git ls-remote --tags origin "refs/tags/$tag"
gh api --paginate 'repos/{owner}/{repo}/releases' --jq '.[].tag_name'
```

Stop on a failed check, matching tag, draft or release. Never move or reuse a
tag. For a new version, repeat PR review and validation. Only with explicit
approval for this SHA and tag, push the single new tag. Never push private history.

```bash
git tag -a "$tag" "$sha" -m "Sky Paste $tag" &&
  git push origin "refs/tags/$tag"
gh run list --workflow release.yml --event push --commit "$sha" \
  --json databaseId,headBranch,headSha,url
```

## Approve signing and verify the draft output

Set `run_id` to the `databaseId` for this tag and SHA. Before approving the
`release` environment, the reviewer confirms the tag resolves to `sha` and
checks the main CI result and [workflow](../.github/workflows/release.yml) at
that commit, including its inline validation and packaging commands. Approval
allows signing and notarization; only a successful signing job allows the
isolated least-privilege job to create a draft. Stop on failure or a
pre-existing draft and investigate before any retry.

```bash
gh run watch "$run_id" --exit-status
git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}"
gh release view "$tag" --json isDraft,tagName,body,assets,url
```

Check all three before downloading into a fresh directory.

- The remote tag's commit (the `^{}` line) and the source SHA in the notes both match `sha`.
- `isDraft` is true, `tagName` matches `tag` and the notes name the expected runner architecture.
- The only uploaded assets are `Sky-Paste-$tag.dmg` and `Sky-Paste-$tag.dmg.sha256`.

```bash
dmg="Sky-Paste-$tag.dmg"
download_dir=$(mktemp -d) &&
  gh release download "$tag" --dir "$download_dir" &&
  (cd "$download_dir" && shasum -a 256 -c "$dmg.sha256" && shasum -a 256 "$dmg")
```

Require a single `OK` for the expected DMG and record its SHA-256. Check that
the DMG contains `Sky Paste.app`, the Applications shortcut and `LICENSE.txt`
matching the commit's [MIT notice](../LICENSE). Keep decrypted symbol-artifact
copies private.

## Hand off for publication

Stop on any mismatch. Give the owner the draft and run URLs, SHA, tag,
architecture, asset names, verified SHA-256 and outstanding native limitations.
Leave the draft unpublished until **separate explicit publication approval**
after inspection. Recheck the approved draft and digest before publishing
that same draft. If anything changed, stop for review. After publication,
confirm the public tag and both downloads and report the public URL and digest.
