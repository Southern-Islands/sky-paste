# Draft a Sky Paste release

## Owner setup

Restrict `v*` tag creation to the release operator and block updates and deletion.
Create the `release` environment with a **tag** deployment rule for `v*` and a
required reviewer who can approve the operator's run. Allow the draft job's
built-in token `contents: write`. No personal GitHub token is needed in Actions.
Use a fresh `xcode-27` runner. Its architecture is the one shipped.

Set these **environment secrets only**, never repository-wide or in PR jobs.

- `DEVELOPER_ID_P12_BASE64` is a base64-encoded .p12 containing one valid Developer ID
  Application certificate and its private key. `DEVELOPER_ID_PASSWORD` is its export password.
- Use an App Store Connect **team** API key authorized for notarization on the signing
  team. Set `ASC_KEY_BASE64` to the base64-encoded .p8, `ASC_KEY_ID` to its key ID and
  `ASC_ISSUER_ID` to the issuer UUID. Individual keys cannot use this issuer option.

Set environment variable `SYMBOLS_CERT_PEM` to the owner's public RSA encryption
certificate. Keep the decryption key offline. Only the encrypted app and dSYM
archive goes to Actions storage. Retrieve it privately before artifact expiry.

## Agent steps

Use the public checkout once the workflow, script and docs are on public `main`.
Set `sha` to the full SHA of the approved release commit on public `main` and
`tag` to `v` plus that commit's `CFBundleShortVersionString` (`v0.1.0` for the
proposed first release). Leave the earlier source preview commit untagged.
Confirm native readiness and inspect the **main push** CI run for the release SHA.

```bash
gh run list --workflow ci.yml --branch main --event push --commit "$sha"
```

Stop if CI is missing, pending or unsuccessful. Only with explicit tag approval,
push the single new tag. Never move a tag or push private history.

```bash
git tag -a "$tag" "$sha" -m "Sky Paste $tag" &&
  git push origin "refs/tags/$tag"
gh run list --workflow release.yml --commit "$sha"
```

Have the reviewer confirm the workflow and CI result for that SHA before approving
the environment. Watch the matching tag run and inspect the draft in a fresh directory.

```bash
gh run watch "$run_id" --exit-status
gh release view "$tag" --json isDraft,tagName,body,assets,url
gh release download "$tag" --dir "$download_dir" &&
  (cd "$download_dir" && shasum -a 256 -c "Sky-Paste-$tag.dmg.sha256")
```

Confirm the draft, commit, architecture and two assets. Report the URL and digest.
Stop on failure or an existing draft and inspect before retrying. Publication
requires separate explicit authorization after inspection.
