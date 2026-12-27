import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const workflow = readFileSync(new URL('../.github/workflows/release.yml', import.meta.url), 'utf8');
const android = workflow.split('\n  build-android:')[1].split('\n  publish-release:')[0];
const [preflight, signing] = android.split('      - name: Build universal APK');
const secrets = {
  KEYSTORE: 'ANDROID_KEYSTORE_BASE64',
  STORE_PASSWORD: 'ANDROID_KEYSTORE_PASSWORD',
  KEY_ALIAS: 'ANDROID_KEY_ALIAS',
  KEY_PASSWORD: 'ANDROID_KEY_PASSWORD',
};

test('v* pushes require every signing secret before building the APK', () => {
  assert.match(workflow, /push:\s+tags: \['v\*'\]/);
  assert.ok(preflight.includes("IS_TAG_RELEASE: ${{ github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v') }}"));
  for (const [name, secret] of Object.entries(secrets)) {
    assert.ok(preflight.includes(`HAS_${name}: \${{ secrets.${secret} != '' }}`), secret);
    assert.ok(signing.includes(`${name}: \${{ secrets.${secret} }}`), secret);
  }
  const missing = Object.keys(secrets).map(name => `"$HAS_${name}" != true`).join(' || ');
  assert.ok(preflight.replace(/\s+/g, ' ').includes(`elif [[ ${missing} ]]; then`));
  assert.match(preflight, /elif \[\[[^\]]+\]\]; then\s+echo "::error::[^"]+"\s+exit 1\s+fi/);
  assert.doesNotMatch(android, /continue-on-error:\s*true/);
});

test('only a manual preview with all secrets empty can copy the debug APK', () => {
  const empty = Object.keys(secrets).map(name => `"$HAS_${name}" == false`).join(' && ');
  const preview = 'if [[ "$IS_TAG_RELEASE" == false && "$GITHUB_EVENT_NAME" == workflow_dispatch && ';
  assert.ok(preflight.replace(/\s+/g, ' ').includes(preview + empty + ' ]]; then'));
  assert.match(preflight, /then\s+echo "::warning::[^"]+"\s+echo "use_debug=true" >> "\$GITHUB_OUTPUT"\s+elif/);
  assert.equal(preflight.match(/use_debug=true/g)?.length, 1);
  assert.ok(signing.includes('USE_DEBUG: ${{ steps.signing.outputs.use_debug }}'));
  assert.match(signing, /if \[\[ "\$USE_DEBUG" == true \]\]; then\s+cp "\$source_apk" "\$apk"\s+else/);
  assert.equal(signing.match(/cp "\$source_apk"/g)?.length, 1);
  assert.match(signing, /"\$signer" sign --ks "\$key"[\s\S]+--out "\$apk" "\$source_apk"/);
});

test('verify the final APK and enforce a configured certificate SHA-256 before uploading', () => {
  const beforeUpload = signing.split('- uses: actions/upload-artifact')[0];
  assert.ok(beforeUpload.includes('ANDROID_EXPECTED_CERT_SHA256: ${{ vars.ANDROID_EXPECTED_CERT_SHA256 }}'));
  assert.ok(beforeUpload.includes('verification=$("$signer" verify --verbose --print-certs "$apk")'));
  assert.match(beforeUpload, /if \[\[ -n "\$ANDROID_EXPECTED_CERT_SHA256" \]\]; then\s+actual=.*certificate SHA-256 digest: .*"\$verification"/);
  const extractor = beforeUpload.match(/sed -nE 's\/([^/]+)\/\\2\/p'/);
  assert.ok(extractor, 'extract the certificate digest from the second capture');
  const digest = 'a1'.repeat(32);
  const certificate = new RegExp(extractor[1]);
  for (const prefix of ['Signer #1', 'V3.0 Signer:']) {
    assert.equal(certificate.exec(`${prefix} certificate SHA-256 digest: ${digest}`)?.[2], digest);
  }
  assert.doesNotMatch(`V3.0 Signer: public key SHA-256 digest: ${digest}`, certificate);
  assert.doesNotMatch(`V3.0 Signer: certificate SHA-256 digest: ${digest}0`, certificate);
  assert.match(beforeUpload, /if \[\[ "\$\{actual,,\}" != "\$\{ANDROID_EXPECTED_CERT_SHA256,,\}" \]\]; then\s+echo "::error::[^"]+"\s+exit 1/);
});

test('ignore local signing material and preserve the Android app identity', () => {
  const ignore = readFileSync(new URL('../.gitignore', import.meta.url), 'utf8').split(/\r?\n/);
  for (const rule of ['client/android/key.properties', '*.jks', '*.keystore']) {
    assert.ok(ignore.includes(rule), rule);
  }
  const gradle = readFileSync(new URL('../client/android/app/build.gradle.kts', import.meta.url), 'utf8');
  assert.match(gradle, /^\s*applicationId = "dev\.cadence\.cadence_client"$/m);
  assert.match(gradle, /^\s*namespace = "dev\.cadence\.cadence_client"$/m);
  assert.ok(gradle.includes('rootProject.file("key.properties")'));
  assert.ok(gradle.includes('signingConfigs.create("release")'));
});
