#!/usr/bin/env python3
"""Bundle the canonical API client into independently installable Pexo skills."""
import argparse
from pathlib import Path
import re
import shutil

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'skills/pexo-agent'
TARGETS = (
    'ai-video-generation', 'explainer-video', 'founder-video', 'image-to-video',
    'launch-video', 'make-a-video', 'product-video', 'saas-video', 'startup-video',
    'text-to-video', 'tiktok-video-ad', 'video-ad', 'youtube-short-maker',
)
CLIENT_SKILLS = ('pexo-agent', *TARGETS)
DEPRECATED_RELATIVE_FILES = (
    Path('scripts/pexo-entitlements.sh'),
    Path('scripts/messages.jq'),
)


def parse_skill_version(skill_md: Path) -> str:
    """Extract metadata.version (preferred) or top-level version from SKILL.md YAML frontmatter."""
    lines = skill_md.read_text(encoding='utf-8').splitlines()
    if not lines or lines[0].strip() != '---':
        return ''
    top_version = ''
    meta_version = ''
    in_metadata = False
    meta_indent = 0
    for raw in lines[1:]:
        if raw.strip() == '---':
            break
        stripped = raw.strip()
        if not stripped or stripped.startswith('#'):
            continue
        indent = len(raw) - len(raw.lstrip(' '))
        if indent == 0:
            in_metadata = False
            m_meta = re.match(r'^metadata\s*:\s*$', raw)
            if m_meta:
                in_metadata = True
                meta_indent = 0
                continue
            m_ver = re.match(r'^version\s*:\s*(.+?)\s*$', raw)
            if m_ver:
                top_version = _unquote_yaml_scalar(m_ver.group(1))
        elif in_metadata:
            if meta_indent == 0:
                meta_indent = indent
            if indent == meta_indent:
                m_ver = re.match(r'^\s+version\s*:\s*(.+?)\s*$', raw)
                if m_ver:
                    meta_version = _unquote_yaml_scalar(m_ver.group(1))
    return meta_version or top_version


def _unquote_yaml_scalar(raw_val: str) -> str:
    val = raw_val.strip()
    if len(val) >= 2 and val[0] in ('"', "'") and val[-1] == val[0]:
        return val[1:-1].strip()
    val = re.sub(r'\s+#.*$', '', val).strip()
    return val


def _is_exec(path: Path) -> bool:
    return bool(path.stat().st_mode & 0o111)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Fail if bundled files differ')
    parser.add_argument('--print-version', type=Path, help='Print parsed version of a SKILL.md file')
    parser.add_argument('--list-client-skills', action='store_true', help='Print the 14 official client skill names')
    args = parser.parse_args()

    if args.print_version is not None:
        ver = parse_skill_version(args.print_version)
        if not ver:
            parser.exit(1, f'Could not parse version from {args.print_version}\n')
        print(ver)
        return

    if args.list_client_skills:
        for skill in CLIENT_SKILLS:
            print(skill)
        return

    files = sorted((SOURCE / 'scripts').glob('*')) + [
        SOURCE / 'references/API.md',
        SOURCE / 'references/SETUP-CHECKLIST.md',
        SOURCE / 'references/TROUBLESHOOTING.md',
    ]
    stale = []
    for source in (SOURCE / 'scripts').glob('*.sh'):
        if not _is_exec(source):
            if args.check:
                stale.append(f'missing +x mode: {source.relative_to(ROOT)}')
            else:
                source.chmod(0o755)

    for name in TARGETS:
        skill_root = ROOT / 'skills' / name
        for deprecated_rel in DEPRECATED_RELATIVE_FILES:
            deprecated_target = skill_root / deprecated_rel
            if deprecated_target.exists():
                if args.check:
                    stale.append(f'deprecated file present: {deprecated_target.relative_to(ROOT)}')
                else:
                    deprecated_target.unlink()

        for source in files:
            target = skill_root / source.relative_to(SOURCE)
            same_bytes = target.exists() and target.read_bytes() == source.read_bytes()
            same_exec = target.exists() and (_is_exec(target) == _is_exec(source))
            if same_bytes and same_exec:
                continue
            if args.check:
                stale.append(str(target.relative_to(ROOT)))
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source, target)
                target.chmod(0o755 if _is_exec(source) else 0o644)

    if stale:
        parser.exit(1, 'Run python3 scripts/sync-agent-client.py:\n' + '\n'.join(stale) + '\n')


if __name__ == '__main__':
    main()
