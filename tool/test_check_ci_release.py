import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from check_ci_release import PLATFORMS, check


class CIReleaseTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.flows = self.root / '.github' / 'workflows'
        self.flows.mkdir(parents=True)

    def setup_platform(self, platform, version='4.9.9'):
        app, file, label = PLATFORMS[platform]
        target = self.root / app / 'pubspec.yaml'
        target.parent.mkdir()
        target.write_text(f'version: {version}\n', encoding='utf-8')
        workflow = self.flows / file
        workflow.write_text(f"run-name: '{label} V{version} 编译 · 手动运行'\n", encoding='utf-8')
        self.write_notes(platform, version)
        return target, workflow

    def write_notes(self, platform, version):
        (self.root / 'RELEASE_NOTES.md').write_text(f'## {platform} {version}\n\n- 改善操作体验。\n', encoding='utf-8')

    def test_drift_and_missing_notes_are_fail_closed(self):
        target, _ = self.setup_platform('Windows')
        self.assertEqual(check('Windows', self.root), '4.9.9')
        (self.root / 'RELEASE_NOTES.md').write_text('## Windows 4.9.8\n\n- 更新。\n', encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'Missing customer release notes'):
            check('Windows', self.root)
        target.write_text('version: 4.10.0\n', encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'run title'):
            check('Windows', self.root)

    def test_patch_carry_syncs_run_title_for_both_platforms(self):
        shell = shutil.which('pwsh') or shutil.which('powershell')
        if not shell:
            self.skipTest('PowerShell unavailable; run this test in Windows CI')
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                target, workflow = self.setup_platform(platform)
                cmd = [shell, '-NoProfile', '-File', str(Path(__file__).with_name('bump_version.ps1')),
                       '-PubspecPath', str(target)]
                subprocess.run(cmd, check=True, capture_output=True)
                self.write_notes(platform, '4.10.0')
                self.assertEqual(check(platform, self.root), '4.10.0', workflow.read_text(encoding='utf-8'))
