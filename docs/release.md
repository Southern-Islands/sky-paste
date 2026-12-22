# Draft a Sky Paste release

**Release on hold pending native readiness and owner approval.** This guide
does not authorize a merge, tag push, environment approval or publication.

## Owner setup

Restrict `v*` tag creation to the release operator and block updates and deletion.
Create separate `release` and `release-draft` environments, each with a **tag**
deployment rule for `v*` and a required reviewer. Allow only the
separate draft job's built-in token `contents: write`. No personal GitHub token
is needed in Actions. Each build, signing and draft job uses a fresh `xcode-27`
runner. Its architecture is the one shipped.

Set these **only as secrets in the signing environment** (`release`).

- `DEVELOPER_ID_P12_BASE64` is a base64-encoded .p12 containing one valid Developer ID
  Application certificate and its private key. `DEVELOPER_ID_PASSWORD` is its export password.
- Use an App Store Connect **team** API key authorized for notarization on the signing
  team. Set `ASC_KEY_BASE64` to the base64-encoded .p8, `ASC_KEY_ID` to its key ID and
  `ASC_ISSUER_ID` to the issuer UUID. Individual keys cannot use this issuer option.

Set repository variable `SYMBOLS_CERT_PEM` to the owner's public RSA encryption
certificate so both isolated jobs can encrypt with it. Keep the decryption key
offline. The final symbols artifact contains separate encrypted signed-app and
dSYM envelopes. Retrieve and decrypt both privately before artifact expiry.

Use a dedicated RSA encryption certificate and matching private key for the
DMG transfer. Keep them separate from the signing and offline symbols keys.

- In `release`, set **variable** `DRAFT_CERT_PEM` to the public certificate in PEM format.
- In `release-draft`, set **secret** `DRAFT_KEY_PEM` to the matching unencrypted
  PEM private key. Never store it at repository scope or on the build or signing runner.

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
the app and dSYM UUIDs match, and encrypts the dSYM before upload. Each build
attempt uploads an immutable archive with the unsigned app, license and source
SHA alongside its digest.
The unsigned build may be public for one day because it comes from the public
tag and carries no Developer ID signature. Treat it as untrusted. The signing
job has no checkout. It checks the digest, source, exact layout, bundle
identity, architecture and UUID presence before using signing credentials.

Anyone with read access can [download Actions artifacts](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts).
The signing job encrypts the stapled DMG before upload. Only the draft job
has its decryption key. It checks the encrypted file against the signing
job's SHA-256 before decryption and checks the recovered DMG against the
original DMG digest. The only plaintext DMG upload goes to a draft release.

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
that commit, including its inline validation and packaging commands. This
approval allows signing and notarization. After signing succeeds, confirm the
same tag, SHA and run ID before approving `release-draft` for private draft
creation only. Check which signing attempt produced the encrypted DMG and
approve within that artifact's one-day lifetime.
The job reads back both draft assets and compares them byte for
byte with the verified DMG and generated checksum.

**Check artifact visibility even on failure or rejection.** Inspect the run's
Artifacts list and the contents of each available archive before expiry.
Expect only `unsigned-…` (unsigned bundle, license and metadata),
`encrypted-symbols-…` (encrypted dSYM), `symbols-…` (encrypted signed app and
dSYM) and `encrypted-release-…` (only `candidate.p7m`). If present, compare
`shasum -a 256 candidate.p7m` with the encrypted candidate digest in the
signing job summary. Stop on any mismatch or plaintext signed candidate.
Check the public Releases page while signed
out. The tag may be visible, but the candidate must be absent. If a run
fails or is rejected, check with write access for a partial draft and leave
it unpublished. Stop if a draft or release already exists for the tag.

**Retrying a failed job.** Investigate the failure first. If the required
artifacts are still available, choose **Re-run failed jobs**. Signing uses
the unsigned app and encrypted symbols from the successful build. Draft
creation uses the encrypted DMG from the successful signing job. Each job
receives the exact artifact names and digests from its producer, even when
the attempt numbers differ. A retry does not extend retention. If an artifact
has expired, rerun its producer and dependent jobs after review.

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

Require a single `OK` for the expected DMG. Match its SHA-256 to the stapled
DMG digest in the signing job summary and record it with the draft URL. Check that
the DMG contains `Sky Paste.app`, the Applications shortcut and `LICENSE.txt`
matching the commit's [MIT notice](../LICENSE). Keep decrypted symbol-artifact
copies private.

## Hand off for publication

Stop on any mismatch. Give the owner the draft and run URLs, SHA, tag,
architecture, asset names, verified SHA-256 and outstanding native limitations.
Leave the draft unpublished until **separate explicit publication approval**
after inspection. Bind approval to the draft URL, tag, source SHA and DMG
digest. Immediately before publication, download both assets again into a
fresh directory and repeat the checks against the approved digest. If
anything changed, stop for review. After publication,
confirm the public tag and both downloads and report the public URL and digest.
