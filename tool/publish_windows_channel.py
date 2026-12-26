"""Publish verified Windows release metadata without shared GitHub API limits."""
import argparse
import base64
import json
import re
import subprocess
import time
from pathlib import Path

REPO = 'Booyong/JIEMEI'
BRANCH = 'main'
CHANNEL_PATH = 'contents/windows-update.json'


def channel(releases):
    result = []
    for release in releases:
        match = re.fullmatch(r'windows-v([0-9]+[.][0-9]+[.][0-9]+)', release.get('tag_name', ''))
        if not match or release.get('draft') or release.get('prerelease'):
            continue
        version = match[1]
        for asset in release.get('assets', []):
            name = 'Jiemei-Windows-v' + version + '-x64.zip'
            expected = 'https://github.com/' + REPO + '/releases/download/windows-v' + version + '/' + name
            if (asset.get('name') == name and asset.get('browser_download_url') == expected
                    and isinstance(asset.get('size'), int) and 0 < asset['size'] <= 536870912
                    and re.fullmatch(r'sha256:[a-fA-F0-9]{64}', asset.get('digest', ''))):
                result.append({key: release[key] for key in ('tag_name', 'body', 'draft', 'prerelease')}
                              | {'assets': [{key: asset[key] for key in ('name', 'size', 'digest', 'browser_download_url')}]})
                break
    result.sort(key=lambda r: tuple(map(int, r['tag_name'][9:].split('.'))), reverse=True)
    if not result:
        raise ValueError('No published Windows package with SHA256')
    return result[:20]


def api(path, payload=None):
    args = ['gh', 'api', 'repos/' + REPO + '/' + path]
    if payload is not None:
        args += ['--method', 'PUT', '--input', '-']
    process = subprocess.run(args, input=json.dumps(payload).encode() if payload else None, capture_output=True)
    if process.returncode:
        raise RuntimeError('GitHub channel request failed: ' + path)
    return json.loads(process.stdout)


def verify_written_channel(write_result, body):
    commit = write_result.get('commit')
    revision = commit.get('sha') if isinstance(commit, dict) else None
    if not isinstance(revision, str) or not re.fullmatch(r'[a-fA-F0-9]{40}', revision):
        raise ValueError('GitHub channel write did not return a valid commit SHA')
    # A branch URL can briefly return the previous contents after a PUT.
    # Read the immutable revision produced by this write, not that moving ref.
    for wait in (0, 1, 2, 4):
        if wait:
            time.sleep(wait)
        try:
            reopened = api(CHANNEL_PATH + '?ref=' + revision)
        except RuntimeError:
            if wait == 4:
                raise
        else:
            if base64.b64decode(reopened['content']) != body:
                raise ValueError('Published channel did not match source at ' + revision)
            return revision


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', required=True)
    args = parser.parse_args()
    releases = []
    for page in range(1, 16):
        batch = api('releases?per_page=100&page=' + str(page))
        releases.extend(batch)
        if len(batch) < 100:
            break
    data = channel(releases)
    body = (json.dumps(data, ensure_ascii=False, indent=2) + '\n').encode()
    Path(args.out).write_bytes(body)
    current = subprocess.run(
        ['gh', 'api', 'repos/' + REPO + '/' + CHANNEL_PATH + '?ref=' + BRANCH],
        capture_output=True)
    payload = {'message': 'Update Windows release channel', 'content': base64.b64encode(body).decode(), 'branch': BRANCH}
    if current.returncode == 0:
        existing = json.loads(current.stdout)
        if base64.b64decode(existing['content']) == body:
            print('WINDOWS_CHANNEL_UNCHANGED=' + data[0]['tag_name'])
            return
        payload['sha'] = existing['sha']
    elif b'404' not in current.stderr:
        raise RuntimeError('Cannot inspect existing Windows channel')
    revision = verify_written_channel(api(CHANNEL_PATH, payload), body)
    print('WINDOWS_CHANNEL_VERIFIED_COMMIT=' + revision)
    print('WINDOWS_CHANNEL_PUBLISHED=' + data[0]['tag_name'])


if __name__ == '__main__':
    main()
