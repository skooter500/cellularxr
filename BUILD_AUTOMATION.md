# Cellular XR: build and deploy automation

When you push to one of the branches below, GitHub Actions builds the app and uploads it to the matching store channel. The setup is the same as skuarewave's.

| Branch     | Google Play track (Android XR) | Meta Horizon channel |
|------------|--------------------------------|----------------------|
| `internal` | internal testing               | (none: Play only)    |
| `alpha`    | closed testing `Android XR`    | ALPHA                |
| `beta`     | beta (open/closed testing)     | BETA                 |
| `release`  | production                     | LIVE                 |

On each push, the workflow in `.github/workflows/build-and-deploy.yml` does the following:

1. Installs Godot `4.7.1`, JDK 17 and the Android SDK.
2. Sets the Android `versionCode` to `1000` plus the run number, so every upload is unique.
3. Exports two builds from `export_presets.cfg`:
   - the **Android XR Play** preset produces `cellularxr.aab` for Google Play;
   - the **Quest** preset produces `cellularxr.apk` for the Meta Horizon Store.

   Both use the package name `org.tunepal.cellular`.
4. Signs both builds with the release keystore.
5. Uploads the `.aab` to Google Play and the `.apk` to the Meta Horizon Store, on the channel the branch maps to.

Each run also keeps both builds as downloadable artifacts for 14 days. If a store upload fails, the build is still there.

The **Quest** and **Android XR** presets build APKs for sideloading during development. CI doesn't use the Android XR one.

## Create the release keystore

Cellular XR needs its own upload key. Don't reuse skuarewave's. Create it once and keep it somewhere safe, outside the repo:

```bash
keytool -genkeypair -v -keystore ~/keys/cellularxr-upload.keystore \
  -alias cellularxr -keyalg RSA -keysize 2048 -validity 10000
```

`keytool` asks for a password and your name and organisation. Once this key has been used for a Google Play listing, it can't be swapped for another key without going through Google support.

The repo's `.gitignore` already excludes `*.keystore` and `*.jks`, so a keystore can't be committed by mistake.

## Secrets to add

Add these on GitHub under **Settings > Secrets and variables > Actions**. With the `gh` CLI, you can run the commands in each section from the repo folder.

### Android signing

| Secret | What it is |
|--------|------------|
| `ANDROID_RELEASE_KEYSTORE_BASE64` | The release keystore, base64-encoded on one line |
| `ANDROID_RELEASE_KEYSTORE_PASSWORD` | The keystore password |
| `ANDROID_RELEASE_KEY_ALIAS` | The key alias, `cellularxr` if you used the command above |

```bash
base64 -w 0 ~/keys/cellularxr-upload.keystore | gh secret set ANDROID_RELEASE_KEYSTORE_BASE64
gh secret set ANDROID_RELEASE_KEY_ALIAS --body cellularxr
gh secret set ANDROID_RELEASE_KEYSTORE_PASSWORD   # prompts for the value
```

### Google Play

| Secret | What it is |
|--------|------------|
| `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` | The full contents of the service-account JSON key |

You can reuse skuarewave's service account. In the Play Console, under **Users and permissions**, give it release permissions for the new Cellular XR app.

```bash
gh secret set GOOGLE_PLAY_SERVICE_ACCOUNT_JSON < path/to/service-account.json
```

### Meta Horizon Store

| Secret | What it is |
|--------|------------|
| `META_APP_ID` | The app ID from the **API** tab of the Cellular XR app in the Meta Horizon Developer Dashboard |
| `META_APP_SECRET` | The app secret from the same tab |

Cellular XR is a new app with its own ID and secret, so don't use skuarewave's values.

## Before the first run

- **Google Play:**
  - Create the app in the Play Console and add the Android XR form factor.
  - Upload the first `.aab` by hand. The action can only upload to an app that already has one.
  - The workflow uploads releases as `draft`, because Play refuses anything else until a release has been rolled out. Once you've rolled out the first release from the Console, set `PLAY_RELEASE_STATUS` in the workflow to `completed`. From then on, approved uploads go out automatically.
- **Meta Horizon:** create the app in the developer dashboard and complete the data-use (privacy) questionnaire. Uploads to a release channel are refused until then.
- **Privacy policy:** both stores ask for a URL. `PRIVACY.md` in this repo has the text. Host it at a public address, for example GitHub Pages or the raw file on GitHub.
- **Age group:** the Meta upload is set to `TEENS_AND_ADULTS`. If your rating is different, change `ageGroup` in the workflow (`MIXED_AGES` or `CHILDREN`).
- **Store assets:** prepare the icon, screenshots and descriptions in each store's console. They aren't part of the build.

## Create the branches

```bash
git push origin main
for b in internal alpha beta release; do
  git branch "$b" main
  git push -u origin "$b"
done
```

To ship from then on, use `git push origin main:internal` (or `:alpha`, `:beta`, `:release`). You can also start a run on any branch by hand from the Actions tab, because the workflow has `workflow_dispatch`.

## Tuning

- **Godot version:** when you upgrade the editor, bump `GODOT_VERSION` in the workflow. The export templates must match the editor version exactly.
- **One store only:** to ship to just one store, delete the other store's deploy step.
