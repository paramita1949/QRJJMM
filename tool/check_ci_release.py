"""Fail fast when the Actions title, app version, or customer notes disagree."""
import argparse
import os
from pathlib import Path
import re

from customer_release_notes import release_notes

ROOT = Path(__file__).resolve().parents[1]
PLATFORMS = {
    'Windows': ('windows_app', 'flutter-windows-build.yml', 'WINDOWS'),
    'Android': ('flutter_app', 'flutter-android-build.yml', '安卓'),
}


def check(platform, root=ROOT, *, include_build=False):
    app, filename, label = PLATFORMS[platform]
    pubspec = (root / app / 'pubspec.yaml').read_text(encoding='utf-8')
    match = re.search(r'^version:[ \t]*(\d+\.\d+\.\d+)(\+\d+)?[ \t]*$', pubspec, re.M)
    if not match:
        raise ValueError(f'Invalid {platform} pubspec version')
    version = match[1]
    workflow = (root / '.github' / 'workflows' / filename).read_text(encoding='utf-8')
    prefix = f"run-name: '{label} V{version} 编译 · "
    if sum(line.startswith(prefix) for line in workflow.splitlines()) != 1:
        raise ValueError(f'{filename}: run title must start with {label} V{version} 编译')
    release_notes(platform, version, root / 'RELEASE_NOTES.md')
    return version + (match[2] or '') if include_build else version


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('platform', choices=PLATFORMS)
    platform = parser.parse_args().platform
    version = check(platform, include_build=platform == 'Android')
    if output := os.environ.get('GITHUB_OUTPUT'):
        with Path(output).open('a', encoding='utf-8') as file:
            file.write(f'version={version}\n')
    print(f'CI_RELEASE_PREFLIGHT_OK={version}')
