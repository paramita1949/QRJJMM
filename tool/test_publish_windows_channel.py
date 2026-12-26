import base64
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import publish_windows_channel as publisher

COMMIT = '1' * 40
PATH = 'contents/windows-update.json'
TAG = 'windows-v4.10.6'
NAME = 'Jiemei-Windows-v4.10.6-x64.zip'
RELEASE = dict(tag_name=TAG, body='更新说明', draft=False, prerelease=False,
               assets=[dict(name=NAME, size=123, digest='sha256:' + 'a' * 64,
                            browser_download_url=f'https://github.com/{publisher.REPO}/releases/download/{TAG}/{NAME}')])


class ChannelTest(unittest.TestCase):
    def run_publish(self, mode='success'):
        self.writes = []
        self.reads = []
        old = dict(content=base64.b64encode(b'old').decode(), sha='old-blob')

        def api(path, payload=None):
            if path.startswith('releases?'):
                return [RELEASE]
            if payload is not None:
                self.writes.append(payload)
                return {'commit': {'sha': COMMIT if mode != 'missing-sha' else ''}}
            self.reads.append(path)
            if path != f'{PATH}?ref={COMMIT}':
                return old  # Mutable branch read is stale after PUT.
            if mode == 'unavailable' or (mode == 'delayed' and len(self.reads) == 1):
                raise RuntimeError('simulated delayed read')
            if mode == 'mismatch':
                return old
            return {'content': self.writes[0]['content']}

        with TemporaryDirectory() as tmp, patch.object(publisher, 'api', side_effect=api), \
                patch.object(publisher.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, json.dumps(old).encode(), b'')), \
                patch('time.sleep'), patch.object(sys, 'argv', ['publisher', '--out', str(Path(tmp) / 'out.json')]), \
                redirect_stdout(io.StringIO()) as stdout:
            publisher.main()
            return stdout.getvalue(), (Path(tmp) / 'out.json').read_bytes()

    def test_stale_branch_does_not_fail_written_commit_verification(self):
        stdout, data = self.run_publish()
        self.assertEqual(self.reads, [f'{PATH}?ref={COMMIT}'])
        self.assertEqual(len(self.writes), 1)
        self.assertEqual(self.writes[0]['sha'], 'old-blob')
        self.assertEqual(self.writes[0]['branch'], 'main')
        self.assertEqual(base64.b64decode(self.writes[0]['content']), data)
        self.assertIn(f'WINDOWS_CHANNEL_PUBLISHED={TAG}', stdout)

    def test_delayed_read_retries_without_rewriting(self):
        self.run_publish('delayed')
        self.assertEqual(self.reads, [f'{PATH}?ref={COMMIT}'] * 2)
        self.assertEqual(len(self.writes), 1)

    def test_genuine_mismatch_fails_without_rewriting(self):
        with self.assertRaisesRegex(ValueError, 'Published channel did not match source'):
            self.run_publish('mismatch')
        self.assertEqual(self.reads, [f'{PATH}?ref={COMMIT}'])
        self.assertEqual(len(self.writes), 1)

    def test_invalid_write_response_cannot_be_reported_as_success(self):
        with self.assertRaisesRegex(ValueError, 'valid commit SHA'):
            self.run_publish('missing-sha')
        self.assertEqual(self.reads, [])

    def test_read_failure_stops_after_bounded_attempts(self):
        with self.assertRaisesRegex(RuntimeError, 'delayed read'):
            self.run_publish('unavailable')
        self.assertEqual(self.reads, [f'{PATH}?ref={COMMIT}'] * 4)
        self.assertEqual(len(self.writes), 1)
