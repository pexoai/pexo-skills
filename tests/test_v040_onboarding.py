"""Comprehensive tests for Pexo Agent Skill v0.4.0 onboarding, diagnostics, interactions, billing, uploads, and packaging."""
import hashlib
import json
import os
from pathlib import Path
import pty
import select
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / 'skills/pexo-agent/scripts'
SYNC_SCRIPT = ROOT / 'scripts/sync-agent-client.py'
NATIVE_CHAT = '/api/chat/native'
QUOTE_PATH = '/api/biz/projects/project/executions/execution/media-confirmation'
SYNTHETIC_KEY = 'sk-SyntheticUnitTestKey0123456789AbCdEf'
SYNTHETIC_KEY_2 = 'sk-RotatedUnitTestKey9876543210ZyXwVuTs'

DEPRECATED_INVITE_CODES = (
    'BV5N38', '3MU4LH', '7M7TJS', '8YUT2H', '3LTZ9V', '8CU9KE', '4WMZ4P',
    '5HWGF5', '8SSGVD', '8CWTEF', '37A5EQ', '6CGFKM', '58RYNH', '6VKKHB',
)
CLIENT_SKILLS = (
    'pexo-agent',
    'ai-video-generation', 'explainer-video', 'founder-video', 'image-to-video',
    'launch-video', 'make-a-video', 'product-video', 'saas-video', 'startup-video',
    'text-to-video', 'tiktok-video-ad', 'video-ad', 'youtube-short-maker',
)


class V040OnboardingTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.fixture = self.dir / 'responses.json'
        self.requests = self.dir / 'requests.jsonl'
        self.state_counter = self.dir / 'route_counts.json'
        self.routes = {}

        # Stateful mock curl that also records stdin (--config -) without exposing secrets in real runs
        curl = self.dir / 'curl'
        curl.write_text('''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
from urllib.parse import urlsplit

args = sys.argv[1:]
def value(flag, default=None):
    return args[args.index(flag) + 1] if flag in args else default

stdin_cfg = ''
if '--config' in args:
    cfg_src = value('--config')
    if cfg_src == '-':
        stdin_cfg = sys.stdin.read()
    elif cfg_src and Path(cfg_src).exists():
        stdin_cfg = Path(cfg_src).read_text()

url = urlsplit(args[-1])
path = url.path + ('?' + url.query if url.query else '')
method = value('-X', 'GET')
body = value('-d')

headers = [args[i + 1] for i, a in enumerate(args[:-1]) if a == '-H']
with open(os.environ['TEST_REQUESTS'], 'a') as f:
    f.write(json.dumps({
        'method': method,
        'path': path,
        'url': args[-1],
        'headers': headers,
        'curl_config': stdin_cfg,
        'args': args,
        'body': json.loads(body) if body else None,
    }) + '\\n')

routes = json.loads(Path(os.environ['TEST_RESPONSES']).read_text())
key = method + ' ' + path
entry = routes.get(key)
if entry is None and url.path == '' and (method + ' /') in routes:
    entry = routes[method + ' /']
if entry is None:
    entry = {'status': 404, 'body': {'error': 'unexpected fixture request ' + path}}

if isinstance(entry, list):
    counts_path = Path(os.environ['TEST_COUNTS'])
    counts = json.loads(counts_path.read_text()) if counts_path.exists() else {}
    idx = counts.get(key, 0)
    response = entry[min(idx, len(entry) - 1)]
    counts[key] = idx + 1
    counts_path.write_text(json.dumps(counts))
else:
    response = entry

raw_body = response.get('raw', json.dumps(response.get('body', {})))
if value('-D'):
    Path(value('-D')).write_text(
        f"HTTP/2 {response.get('status', 200)}\\r\\n"
        f"Content-Type: {response.get('content_type', 'application/json')}\\r\\n\\r\\n"
    )
if value('-o'):
    out_target = value('-o')
    if out_target != '/dev/null':
        Path(out_target).write_text(raw_body)
else:
    print(raw_body)
if value('-w'):
    print(response.get('status', 200), end='')
sys.exit(response.get('exit', 0))
''')
        curl.chmod(0o755)

        clean_env = {k: v for k, v in os.environ.items() if not k.startswith('PEXO_')}
        self.env = {
            **clean_env,
            'PATH': str(self.dir) + os.pathsep + clean_env.get('PATH', ''),
            'HOME': str(self.dir / 'home'),
            'PEXO_TMP_DIR': str(self.dir / 'downloads'),
            'PEXO_PAUSED_REREAD_DELAY': '0',
            'TEST_RESPONSES': str(self.fixture),
            'TEST_REQUESTS': str(self.requests),
            'TEST_COUNTS': str(self.state_counter),
        }
        (self.dir / 'home').mkdir(parents=True, exist_ok=True)

    def set_route(self, path, body=None, method='GET', status=200, **extra):
        payload = {'status': status, **extra}
        if body is not None:
            payload['body'] = body
        self.routes[f'{method} {path}'] = payload

    def set_route_sequence(self, path, sequence, method='GET'):
        self.routes[f'{method} {path}'] = sequence

    def calls(self):
        if not self.requests.exists():
            return []
        return [json.loads(line) for line in self.requests.read_text().splitlines()]

    def run_script(self, script_name, *args, env_overrides=None, stdin_text=None):
        self.fixture.write_text(json.dumps(self.routes))
        run_env = dict(self.env)
        if env_overrides:
            for k, v in env_overrides.items():
                if v is None:
                    run_env.pop(k, None)
                else:
                    run_env[k] = v
        return subprocess.run(
            ['bash', str(CLIENT / script_name), *args],
            env=run_env,
            input=stdin_text,
            stdin=subprocess.DEVNULL if stdin_text is None else None,
            text=True,
            capture_output=True,
            timeout=15,
        )

    # ─── 1. pexo-configure.sh tests ───────────────────────────────────────────

    def test_configure_creates_private_parent_dir_and_0600_file_without_echoing_key(self):
        cfg_path = self.dir / 'home/.pexo/config'
        res = self.run_script('pexo-configure.sh', '--stdin', '--json', stdin_text=SYNTHETIC_KEY + '\n')
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertNotIn(SYNTHETIC_KEY, res.stdout)
        self.assertNotIn(SYNTHETIC_KEY[:8], res.stdout)
        self.assertNotIn(SYNTHETIC_KEY, res.stderr)
        parsed = json.loads(res.stdout)
        self.assertTrue(parsed['ok'])
        self.assertEqual(parsed['apiKey'], f'configured (len={len(SYNTHETIC_KEY)})')
        parent_mode = stat.S_IMODE(cfg_path.parent.stat().st_mode)
        file_mode = stat.S_IMODE(cfg_path.stat().st_mode)
        self.assertEqual(parent_mode, 0o700)
        self.assertEqual(file_mode, 0o600)
        self.assertEqual(parsed['client'], 'cli')
        self.assertEqual(cfg_path.read_text(), f'PEXO_API_KEY="{SYNTHETIC_KEY}"\nPEXO_CLIENT="cli"\n')

    def test_configure_preserves_existing_parent_dir_permissions_and_other_settings(self):
        shared_dir = self.dir / 'existing_dir'
        shared_dir.mkdir()
        shared_dir.chmod(0o755)
        before_mode = stat.S_IMODE(shared_dir.stat().st_mode)
        self.assertEqual(before_mode, 0o755)

        cfg_path = shared_dir / 'pexo.conf'
        cfg_path.write_text(
            '# Team comment\n'
            'PEXO_BASE_URL="https://www.pexo.ai"\n'
            '  export PEXO_API_KEY = "sk-OldFirstKeyValue0123456789"\n'
            'PEXO_UPLOAD_TIMEOUT=900\n'
            'PEXO_API_KEY=sk-OldDuplicateKey0123456789\n'
        )
        cfg_path.chmod(0o600)

        # Rotating key when old key is in file must NOT trigger host env conflict!
        res = self.run_script(
            'pexo-configure.sh', '--stdin',
            env_overrides={'PEXO_CONFIG': str(cfg_path)},
            stdin_text=SYNTHETIC_KEY_2,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        after_mode = stat.S_IMODE(shared_dir.stat().st_mode)
        self.assertEqual(after_mode, before_mode)
        self.assertEqual(stat.S_IMODE(cfg_path.stat().st_mode), 0o600)
        self.assertEqual(
            cfg_path.read_text(),
            '# Team comment\n'
            'PEXO_BASE_URL="https://www.pexo.ai"\n'
            f'PEXO_API_KEY="{SYNTHETIC_KEY_2}"\n'
            'PEXO_UPLOAD_TIMEOUT=900\n'
            'PEXO_CLIENT="cli"\n',
        )

    def test_configure_rejects_host_env_conflicts_and_non_prod_base_url_with_exit_3(self):
        cfg_path = self.dir / 'home/.pexo/config'
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        original = f'PEXO_API_KEY="{SYNTHETIC_KEY}"\n'
        cfg_path.write_text(original)
        cfg_path.chmod(0o600)

        # Case A: Host exported empty PEXO_API_KEY=""
        res_empty_env = self.run_script(
            'pexo-configure.sh', '--stdin',
            env_overrides={'PEXO_API_KEY': ''},
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(res_empty_env.returncode, 3)
        self.assertIn('unset PEXO_API_KEY', res_empty_env.stderr)
        self.assertEqual(cfg_path.read_text(), original)

        # Case B: Host exported a different PEXO_API_KEY
        res_diff_env = self.run_script(
            'pexo-configure.sh', '--stdin',
            env_overrides={'PEXO_API_KEY': SYNTHETIC_KEY},
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(res_diff_env.returncode, 3)
        self.assertEqual(cfg_path.read_text(), original)

        # Case C: Existing config file has test2 PEXO_BASE_URL without --allow-custom-base-url
        test2_original = '# test2 config\nPEXO_BASE_URL="https://test2.pexo.ai"\n' + original
        cfg_path.write_text(test2_original)
        res_file_test2 = self.run_script('pexo-configure.sh', '--stdin', stdin_text=SYNTHETIC_KEY_2 + '\n')
        self.assertEqual(res_file_test2.returncode, 3)
        self.assertIn('line 2', res_file_test2.stderr)
        self.assertNotIn('unset PEXO_BASE_URL', res_file_test2.stderr)
        self.assertEqual(cfg_path.read_text(), test2_original)

        # Case D: Host env has test2 PEXO_BASE_URL without --allow-custom-base-url
        cfg_path.write_text(original)
        res_env_test2 = self.run_script(
            'pexo-configure.sh', '--stdin',
            env_overrides={'PEXO_BASE_URL': 'https://test2.pexo.ai'},
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(res_env_test2.returncode, 3)
        self.assertIn('unset PEXO_BASE_URL', res_env_test2.stderr)
        self.assertEqual(cfg_path.read_text(), original)

        # Case E: With --allow-custom-base-url, test2 succeeds
        cfg_path.write_text(test2_original)
        res_allowed = self.run_script(
            'pexo-configure.sh', '--stdin', '--allow-custom-base-url',
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(res_allowed.returncode, 0, res_allowed.stderr)
        self.assertIn(f'PEXO_API_KEY="{SYNTHETIC_KEY_2}"', cfg_path.read_text())

    def test_configure_rejects_invalid_keys_and_cli_positional_keys_without_touching_file(self):
        cfg_path = self.dir / 'home/.pexo/config'
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        original = f'PEXO_API_KEY="{SYNTHETIC_KEY}"\n'
        cfg_path.write_text(original)

        # Positional CLI flag key must fail exit 2 and never echo the key
        pos = self.run_script('pexo-configure.sh', SYNTHETIC_KEY_2)
        self.assertEqual(pos.returncode, 2)
        self.assertNotIn(SYNTHETIC_KEY_2, pos.stdout + pos.stderr)
        self.assertEqual(cfg_path.read_text(), original)

        bad_inputs = [
            '',
            'not-starting-with-sk-0123456789012345',
            'sk-too-short',
            'sk-btl8YY••••••••••••••',
            'sk-12345678...9012345678',
            'sk-your-key-placeholder-12345',
            'sk-<paste-your-key-here>',
            f'{SYNTHETIC_KEY_2}\nextra-line',
            'sk-has spaces inside 1234567890',
        ]
        for bad in bad_inputs:
            with self.subTest(bad=bad):
                res = self.run_script('pexo-configure.sh', '--stdin', stdin_text=bad)
                self.assertEqual(res.returncode, 2)
                self.assertEqual(cfg_path.read_text(), original)

    def test_configure_prompt_requires_tty_and_succeeds_on_pty(self):
        cfg_path = self.dir / 'home/.pexo/config'
        non_tty = self.run_script('pexo-configure.sh', '--prompt')
        self.assertEqual(non_tty.returncode, 2)
        self.assertFalse(cfg_path.exists())

        master_fd, slave_fd = pty.openpty()
        try:
            proc = subprocess.Popen(
                ['bash', str(CLIENT / 'pexo-configure.sh'), '--prompt'],
                stdin=slave_fd,
                stdout=slave_fd,
                stderr=slave_fd,
                env=self.env,
                start_new_session=True,
                close_fds=True,
            )
            os.close(slave_fd)
            slave_fd = -1
            # Read until prompt appears (ensuring read -rsp has disabled TTY echo before writing)
            prompt_buf = ''
            while 'Pexo API key:' not in prompt_buf:
                rlist, _, _ = select.select([master_fd], [], [], 3.0)
                if not rlist:
                    break
                prompt_buf += os.read(master_fd, 1024).decode('utf-8', errors='replace')
            self.assertIn('Pexo API key:', prompt_buf)
            os.write(master_fd, (SYNTHETIC_KEY + '\n').encode('utf-8'))
            output_chunks = [prompt_buf]
            while True:
                rlist, _, _ = select.select([master_fd], [], [], 3.0)
                if not rlist:
                    break
                try:
                    chunk = os.read(master_fd, 4096)
                    if not chunk:
                        break
                    output_chunks.append(chunk.decode('utf-8', errors='replace'))
                except OSError:
                    break
            rc = proc.wait(timeout=5)
            pty_output = ''.join(output_chunks)
            self.assertEqual(rc, 0, pty_output)
            self.assertNotIn(SYNTHETIC_KEY, pty_output)
            self.assertEqual(cfg_path.read_text(), f'PEXO_API_KEY="{SYNTHETIC_KEY}"\nPEXO_CLIENT="cli"\n')
        finally:
            if slave_fd != -1:
                os.close(slave_fd)
            os.close(master_fd)

    # ─── 2. pexo-doctor.sh & User-Agent attribution tests ─────────────────────

    def _write_valid_config(self):
        cfg_path = self.dir / 'home/.pexo/config'
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        cfg_path.write_text(f'PEXO_API_KEY="{SYNTHETIC_KEY}"\n')
        cfg_path.chmod(0o600)
        return cfg_path

    def test_doctor_validates_bff_shapes_zero_secret_leak_and_distinct_user_agent(self):
        self._write_valid_config()
        self.set_route('', {}, status=200)
        for valid_payload in [
            {'code': 200, 'data': {'projects': []}},
            {'code': 200, 'data': {'projects': [{'projectId': 'p_1'}]}},
            {'code': 200, 'data': []},
            {'code': 200, 'data': {'list': []}},
        ]:
            with self.subTest(payload=valid_payload):
                self.requests.unlink(missing_ok=True)
                self.set_route('/api/biz/projects?page_size=1', valid_payload)
                res = self.run_script('pexo-doctor.sh', '--json')
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertNotIn(SYNTHETIC_KEY, res.stdout + res.stderr)
                self.assertNotIn(SYNTHETIC_KEY[:6], res.stdout + res.stderr)
                doc = json.loads(res.stdout)
                self.assertTrue(doc['ok'])
                self.assertEqual(doc['nextAction'], 'READY')
                api_call = self.calls()[-1]
                self.assertIn('user-agent = "pexo-agent-skill/0.4.0 (doctor; client=cli)"', api_call['curl_config'])
                # Ensure Authorization header was NOT exposed in CLI args
                self.assertFalse(any(SYNTHETIC_KEY in a for a in api_call['args']))

        # Verify business scripts use standard non-doctor User-Agent with client=<PEXO_CLIENT>
        self.requests.unlink(missing_ok=True)
        self.set_route('/api/biz/projects?page=1&page_size=20', {'code': 200, 'data': {'projects': []}})
        list_res = self.run_script('pexo-project-list.sh')
        self.assertEqual(list_res.returncode, 0, list_res.stderr)
        biz_call = self.calls()[-1]
        self.assertIn('user-agent = "pexo-agent-skill/0.4.0 (client=cli)"', biz_call['curl_config'])
        self.assertNotIn('doctor;', biz_call['curl_config'])

    def test_client_attribution_flag_persistence_path_inference_and_user_agents(self):
        cfg_path = self.dir / 'home/.pexo/config'
        self.set_route('', {}, status=200)
        self.set_route('/api/biz/projects?page_size=1', {'code': 200, 'data': {'projects': []}})
        self.set_route('/api/biz/projects?page=1&page_size=20', {'code': 200, 'data': {'projects': []}})

        # 1. Invalid --client is rejected with exit 2
        bad = self.run_script('pexo-configure.sh', '--stdin', '--client', 'unknown-ide', stdin_text=SYNTHETIC_KEY + '\n')
        self.assertEqual(bad.returncode, 2)
        self.assertFalse(cfg_path.exists())

        # 2. Explicit --client distinguishes codex vs grok sharing ~/.agents/skills/pexo-agent
        for client_id in ('claude-code', 'codex', 'grok', 'openclaw', 'cli'):
            with self.subTest(client_id=client_id):
                res = self.run_script(
                    'pexo-configure.sh', '--stdin', '--client', client_id, '--json',
                    stdin_text=SYNTHETIC_KEY + '\n',
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertEqual(json.loads(res.stdout)['client'], client_id)
                self.assertIn(f'PEXO_CLIENT="{client_id}"', cfg_path.read_text())

                self.requests.unlink(missing_ok=True)
                doc_res = self.run_script('pexo-doctor.sh', '--json')
                self.assertEqual(doc_res.returncode, 0, doc_res.stderr)
                self.assertIn(
                    f'user-agent = "pexo-agent-skill/0.4.0 (doctor; client={client_id})"',
                    self.calls()[-1]['curl_config'],
                )

                self.requests.unlink(missing_ok=True)
                biz_res = self.run_script('pexo-project-list.sh')
                self.assertEqual(biz_res.returncode, 0, biz_res.stderr)
                self.assertIn(
                    f'user-agent = "pexo-agent-skill/0.4.0 (client={client_id})"',
                    self.calls()[-1]['curl_config'],
                )

        # 3. Directory auto-inference when --client is omitted (.claude / .codex / .cursor / .openclaw)
        for folder, expected_client in (
            ('.claude', 'claude-code'),
            ('.codex', 'codex'),
            ('.cursor', 'grok'),
            ('.openclaw', 'openclaw'),
        ):
            with self.subTest(folder=folder):
                host_scripts = self.dir / folder / 'skills/pexo-agent/scripts'
                host_scripts.mkdir(parents=True, exist_ok=True)
                for fname in ('_common.sh', 'pexo-configure.sh', 'pexo-doctor.sh', 'pexo-project-list.sh'):
                    shutil.copy2(CLIENT / fname, host_scripts / fname)
                inferred_cfg = self.dir / f'cfg_{expected_client}'
                env = dict(self.env, PEXO_CONFIG=str(inferred_cfg))
                proc = subprocess.run(
                    ['bash', str(host_scripts / 'pexo-configure.sh'), '--stdin', '--json'],
                    input=SYNTHETIC_KEY + '\n',
                    text=True,
                    capture_output=True,
                    env=env,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(json.loads(proc.stdout)['client'], expected_client)
                self.assertIn(f'PEXO_CLIENT="{expected_client}"', inferred_cfg.read_text())

    def test_doctor_catches_all_http_and_malformed_bff_failures_as_exit_1_single_json(self):
        self._write_valid_config()
        self.set_route('', {}, status=200)
        failure_cases = [
            ('http_401_invalid', {'status': 401, 'body': {'code': 401, 'data': {'error': 'INVALID_API_KEY', 'message': 'bad key'}}}),
            ('http_401_internal', {'status': 401, 'body': {'code': 401, 'data': {'error': 'INTERNAL_ERROR', 'message': 'proxy timeout'}}}),
            ('http_403', {'status': 403, 'body': {'error': 'forbidden'}}),
            ('http_409', {'status': 409, 'body': {'message': 'conflict'}}),
            ('http_429', {'status': 429, 'body': {'message': 'rate limit'}}),
            ('http_500', {'status': 500, 'body': {'message': 'server error'}}),
            ('curl_timeout', {'status': 0, 'raw': '', 'exit': 28}),
            ('html_200_jq_exit5', {'status': 200, 'raw': '<html><body>502 Bad Gateway</body></html>'}),
            ('empty_200', {'status': 200, 'raw': ''}),
            ('multi_json_200', {'status': 200, 'raw': '{"code":200,"data":[]}\n{"code":200,"data":[]}'}),
            ('biz_code_500', {'status': 200, 'body': {'code': 500, 'message': 'failed', 'data': None}}),
            ('wrong_data_shape', {'status': 200, 'body': {'code': 200, 'data': {'unexpected': True}}}),
        ]
        for label, route_spec in failure_cases:
            with self.subTest(case=label):
                self.routes['GET /api/biz/projects?page_size=1'] = route_spec
                res = self.run_script('pexo-doctor.sh', '--json')
                self.assertEqual(res.returncode, 1, f'{label} returned {res.returncode}: {res.stdout} / {res.stderr}')
                self.assertNotIn(SYNTHETIC_KEY, res.stdout + res.stderr)
                parsed = json.loads(res.stdout)
                self.assertIsInstance(parsed, dict)
                self.assertFalse(parsed['ok'])
                self.assertEqual(parsed['nextAction'], 'FIX_REQUIRED')
                self.assertGreaterEqual(parsed['errorCount'], 1)

    # ─── 3. Interactions, 20s first poll, and ambiguity protection ────────────

    def _setup_native_project(self):
        self._write_valid_config()
        self.set_route('/api/biz/projects/project', {'code': 200, 'data': {'projectId': 'project', 'agentRuntime': 'native'}})

    def test_chat_returns_20s_first_poll_and_accepts_all_three_billing_modes(self):
        self._setup_native_project()
        self.set_route(NATIVE_CHAT, {'executionId': 'exec_1', 'projectId': 'project', 'status': 'queued'}, method='POST', status=202)
        for mode in ('always', 'threshold', 'never'):
            res = self.run_script('pexo-chat.sh', 'project', 'Create a teaser', '--billing-confirmation-mode', mode)
            self.assertEqual(res.returncode, 0, res.stderr)
            receipt = json.loads(res.stdout)
            self.assertEqual(receipt['pollAfterSeconds'], 20)
            self.assertEqual(self.calls()[-1]['body']['message']['billingPolicy'], mode)

    def test_interactions_filter_by_active_execution_id_and_stop_on_ambiguity(self):
        self._setup_native_project()
        stale_item = {
            'kind': 'interaction', 'status': 'pending', 'executionId': 'old_cancelled_exec',
            'payload': {'interaction': {
                'kind': 'question', 'interactionId': 'int_old',
                'questions': [{'kind': 'text', 'questionId': 'q_old', 'prompt': 'Old?'}],
            }},
        }
        active_item = {
            'kind': 'interaction', 'status': 'pending', 'executionId': 'exec_active',
            'payload': {'interaction': {
                'kind': 'question', 'interactionId': 'int_now',
                'questions': [
                    {'kind': 'single_select', 'questionId': 'aspect', 'prompt': 'Aspect ratio?',
                     'options': [{'optionId': '16_9', 'label': '16:9'}, {'optionId': '9_16', 'label': '9:16'}]},
                    {'kind': 'multi_select', 'questionId': 'channels', 'prompt': 'Channels?',
                     'options': [{'optionId': 'yt', 'label': 'YouTube'}, {'optionId': 'tt', 'label': 'TikTok'}]},
                    {'kind': 'text', 'questionId': 'brand', 'prompt': 'Brand name?'},
                ],
            }},
        }
        # Stale + duplicate active interactionId -> deduplicates to 1 INTERACT
        self.set_route(f'{NATIVE_CHAT}?projectId=project', {
            'revision': 2,
            'execution': {'executionId': 'exec_active', 'projectId': 'project', 'status': 'paused'},
            'items': [stale_item, active_item, active_item],
        })
        get_res = self.run_script('pexo-project-get.sh', 'project')
        self.assertEqual(get_res.returncode, 0, get_res.stderr)
        status_doc = json.loads(get_res.stdout)
        self.assertEqual(status_doc['nextAction'], 'INTERACT')
        self.assertEqual(status_doc['pendingInteraction']['interactionId'], 'int_now')

        # Invalid answers (missing field / wrong type) rejected with exit 2 before POST
        bad_ans = self.run_script(
            'pexo-interact.sh', 'project', 'exec_active', 'int_now',
            '--answers', json.dumps({'aspect': '16_9', 'channels': 'not-an-array', 'brand': 'Pexo'}),
        )
        self.assertEqual(bad_ans.returncode, 2)
        self.assertFalse(any(c['method'] == 'POST' for c in self.calls()))

        # Valid answer submits to /api/chat/native and returns pollAfterSeconds: 20
        self.set_route(NATIVE_CHAT, {'executionId': 'exec_active', 'projectId': 'project', 'status': 'running'}, method='POST', status=200)
        ok_ans = self.run_script(
            'pexo-interact.sh', 'project', 'exec_active', 'int_now',
            '--answers', json.dumps({'aspect': '16_9', 'channels': ['yt', 'tt'], 'brand': 'Acme Coffee'}),
        )
        self.assertEqual(ok_ans.returncode, 0, ok_ans.stderr)
        reply_doc = json.loads(ok_ans.stdout)
        self.assertEqual(reply_doc['pollAfterSeconds'], 20)
        self.assertEqual(self.calls()[-1]['body'], {
            'projectId': 'project',
            'executionId': 'exec_active',
            'interactionId': 'int_now',
            'response': {
                'action': 'accept',
                'answers': {'aspect': '16_9', 'channels': ['yt', 'tt'], 'brand': 'Acme Coffee'},
            },
        })

        # Single --answer on multi_select question auto-wraps as JSON string array
        ok_single_multi = self.run_script(
            'pexo-interact.sh', 'project', 'exec_active', 'int_now',
            '--answer', 'aspect=16_9',
            '--answer', 'channels=yt',
            '--answer', 'brand=Acme Coffee',
        )
        self.assertEqual(ok_single_multi.returncode, 0, ok_single_multi.stderr)
        self.assertEqual(self.calls()[-1]['body']['response']['answers']['channels'], ['yt'])

        # >1 distinct pending interactions in active execution -> exit 1 & project link
        second_active = {
            'kind': 'interaction', 'status': 'pending', 'executionId': 'exec_active',
            'payload': {'interaction': {
                'kind': 'question', 'interactionId': 'int_second',
                'questions': [{'kind': 'text', 'questionId': 'q2', 'prompt': 'Second?'}],
            }},
        }
        self.set_route(f'{NATIVE_CHAT}?projectId=project', {
            'revision': 3,
            'execution': {'executionId': 'exec_active', 'projectId': 'project', 'status': 'paused'},
            'items': [active_item, second_active],
        })
        ambig_get = self.run_script('pexo-project-get.sh', 'project')
        self.assertEqual(ambig_get.returncode, 1)
        ambig_doc = json.loads(ambig_get.stdout)
        self.assertEqual(ambig_doc['nextAction'], 'AMBIGUOUS_INTERACTION')
        self.assertEqual(ambig_doc['projectUrl'], 'https://pexo.ai/project/project')

        self.requests.unlink(missing_ok=True)
        ambig_interact = self.run_script('pexo-interact.sh', 'project', 'exec_active', 'int_now', '--decline')
        self.assertEqual(ambig_interact.returncode, 1)
        self.assertIn('https://pexo.ai/project/project', ambig_interact.stderr)
        self.assertFalse(any(c['method'] == 'POST' for c in self.calls()))

    # ─── 4. Billing confirm 3-step & --claim-sample tests ─────────────────────

    def test_billing_confirm_3_step_and_claim_sample_rules(self):
        self._setup_native_project()
        # Execution switched -> stops before media-confirmation
        self.set_route(f'{NATIVE_CHAT}?projectId=project', {
            'revision': 1, 'items': [],
            'execution': {'executionId': 'different_exec', 'projectId': 'project', 'status': 'completed'},
        })
        switched = self.run_script('pexo-billing-confirm.sh', 'project', 'execution', 'q1', '--approve')
        self.assertEqual(switched.returncode, 1)
        self.assertFalse(any(c['path'] == QUOTE_PATH for c in self.calls()))

        # Active execution matches; test full free sample claim
        self.set_route(f'{NATIVE_CHAT}?projectId=project', {
            'revision': 1, 'items': [],
            'execution': {'executionId': 'execution', 'projectId': 'project', 'status': 'completed'},
        })
        sample_quote = {
            'executionId': 'execution', 'status': 'pending', 'quoteId': 'q_sample',
            'estimatedCredits': 200, 'availableCredits': 80, 'sufficient': False, 'sampleCredits': 200,
        }
        self.set_route(QUOTE_PATH, {'code': 200, 'data': sample_quote})
        self.set_route(QUOTE_PATH, {'code': 200, 'data': {**sample_quote, 'status': 'approved'}}, method='POST')

        ok_sample = self.run_script('pexo-billing-confirm.sh', 'project', 'execution', 'q_sample', '--approve', '--claim-sample')
        self.assertEqual(ok_sample.returncode, 0, ok_sample.stderr)
        self.assertEqual(self.calls()[-1]['body'], {'quoteId': 'q_sample', 'approve': True, 'claimSample': True})

        # Partial sample offset anomaly with insufficient balance -> rejected without POST
        self.requests.unlink(missing_ok=True)
        partial_quote = {**sample_quote, 'sampleCredits': 100}
        self.set_route(QUOTE_PATH, {'code': 200, 'data': partial_quote})
        bad_partial = self.run_script('pexo-billing-confirm.sh', 'project', 'execution', 'q_sample', '--approve', '--claim-sample')
        self.assertEqual(bad_partial.returncode, 1)
        self.assertFalse(any(c['method'] == 'POST' for c in self.calls()))

        # 412 sample expired -> fails cleanly and NEVER auto-converts to full-price POST
        self.requests.unlink(missing_ok=True)
        self.set_route(QUOTE_PATH, {'code': 200, 'data': sample_quote})
        self.set_route(QUOTE_PATH, {'message': 'sample_expired'}, method='POST', status=412)
        expired = self.run_script('pexo-billing-confirm.sh', 'project', 'execution', 'q_sample', '--user-approved', '--claim-sample')
        self.assertEqual(expired.returncode, 1)
        posts = [c for c in self.calls() if c['method'] == 'POST']
        self.assertEqual(len(posts), 1)
        self.assertTrue(posts[0]['body']['claimSample'])

    # ─── 5. Uploads (svg/tif/webm/m4v), Bare Asset IDs, and 403 Refresh ───────

    def test_new_upload_formats_and_size_boundaries(self):
        self._write_valid_config()
        prefix = '/api/biz/projects/project/assets/'
        self.set_route(prefix + 'upload-credential', {'code': 200, 'data': {
            'assetId': 'a_12345678', 'storagePath': 'folder/f', 'uploadUrl': 'https://storage.invalid/put',
        }}, method='POST')
        self.set_route('/put', {}, method='PUT')
        self.set_route(prefix + 'a_12345678/finalize', {}, method='POST')

        # Headless SVG without <?xml -> forced image/svg+xml
        svg = self.dir / 'logo.SVG'
        svg.write_text('<svg viewBox="0 0 10 10"><rect width="10" height="10"/></svg>')
        res_svg = self.run_script('pexo-upload.sh', 'project', str(svg))
        self.assertEqual(res_svg.returncode, 0, res_svg.stderr)
        fin_svg = self.calls()[-1]['body']
        self.assertEqual(fin_svg['asset_type'], 'IMAGE')
        self.assertEqual(fin_svg['mime_type'], 'image/svg+xml')

        # m4v fallback MIME -> video/x-m4v, tif -> IMAGE, webm -> VIDEO
        for fname, expected_type, expected_mime in [
            ('clip.m4v', 'VIDEO', 'video/x-m4v'),
            ('scan.tif', 'IMAGE', None),
            ('recording.webm', 'VIDEO', None),
        ]:
            p = self.dir / fname
            p.write_bytes(b'synthetic media payload')
            r = self.run_script('pexo-upload.sh', 'project', str(p))
            self.assertEqual(r.returncode, 0, r.stderr)
            fin = self.calls()[-1]['body']
            self.assertEqual(fin['asset_type'], expected_type)
            if expected_mime:
                self.assertEqual(fin['mime_type'], expected_mime)

        # Oversized SVG (> 5 MB) stops with exit 2 before network
        self.requests.unlink(missing_ok=True)
        big_svg = self.dir / 'oversize.svg'
        with big_svg.open('wb') as f:
            f.truncate(5 * 1024 * 1024 + 1)
        over_res = self.run_script('pexo-upload.sh', 'project', str(big_svg))
        self.assertEqual(over_res.returncode, 2)
        self.assertEqual(self.calls(), [])

    def test_native_chat_rejects_bare_asset_ids_with_exit_2(self):
        self._setup_native_project()
        bare = self.run_script('pexo-chat.sh', 'project', 'Please use a_12345678 in intro')
        self.assertEqual(bare.returncode, 2)
        self.assertIn('a_12345678', bare.stderr)
        self.assertEqual(self.calls(), [])

    def test_asset_get_three_stage_403_handling_and_auto_refresh(self):
        self._write_valid_config()
        meta_path = '/api/biz/projects/project/assets/a_vid1234'
        dl_path = meta_path + '/download-url?remove_watermark=true'
        self.set_route(meta_path, {'code': 200, 'data': {'fileName': 'out.mp4', 'assetStatus': 'FINAL'}})

        # Stage 2: Free plan paid-plan entitlement error -> returns both projectUrl and upgradeUrl
        self.set_route(dl_path, {'code': 403, 'data': {'error': 'download requires paid plan', 'message': 'download requires paid plan'}}, status=403)
        paid_res = self.run_script('pexo-asset-get.sh', 'project', 'a_vid1234')
        self.assertEqual(paid_res.returncode, 1)
        paid_err = json.loads(paid_res.stderr.strip().splitlines()[-1])
        self.assertEqual(paid_err['code'], 'DOWNLOAD_REQUIRES_PAID_PLAN')
        self.assertEqual(paid_err['projectUrl'], 'https://pexo.ai/project/project')
        self.assertEqual(paid_err['upgradeUrl'], 'https://pexo.ai/project/project?billing=pricing')
        self.assertIn('https://pexo.ai/project/project', paid_err['message'])
        self.assertIn('https://pexo.ai/project/project?billing=pricing', paid_err['message'])

        # Stage 3a: First signed URL returns 403 -> auto-refreshes /download-url -> second URL returns 200
        self.state_counter.unlink(missing_ok=True)
        self.set_route_sequence(dl_path, [
            {'status': 200, 'body': {'code': 200, 'data': {'url': 'https://oss.invalid/out.mp4?sig=expiredSecret111', 'withWatermark': False}}},
            {'status': 200, 'body': {'code': 200, 'data': {'url': 'https://oss.invalid/out.mp4?sig=freshSecret222', 'withWatermark': False}}},
        ])
        self.set_route('/out.mp4?sig=expiredSecret111', {}, status=403, raw='AccessDenied')
        self.set_route('/out.mp4?sig=freshSecret222', {}, status=200, raw='mp4-bytes-ok')
        refreshed = self.run_script('pexo-asset-get.sh', 'project', 'a_vid1234')
        self.assertEqual(refreshed.returncode, 0, refreshed.stderr)
        out_doc = json.loads(refreshed.stdout)
        self.assertEqual(Path(out_doc['localPath']).read_text(), 'mp4-bytes-ok')
        self.assertEqual(out_doc['projectUrl'], 'https://pexo.ai/project/project')

        # Stage 3b: Both initial and refreshed signed URLs return 403 -> SIGNED_URL_EXPIRED_OR_DENIED with zero signature leak
        self.state_counter.unlink(missing_ok=True)
        self.set_route('/out.mp4?sig=freshSecret222', {}, status=403, raw='AccessDenied')
        still_denied = self.run_script('pexo-asset-get.sh', 'project', 'a_vid1234')
        self.assertEqual(still_denied.returncode, 1)
        self.assertIn('SIGNED_URL_EXPIRED_OR_DENIED', still_denied.stderr)
        self.assertNotIn('expiredSecret111', still_denied.stderr + still_denied.stdout)
        self.assertNotIn('freshSecret222', still_denied.stderr + still_denied.stdout)

    # ─── 6. OpenClaw 3-branch command & Repo Packaging Invariants ─────────────

    def test_openclaw_three_branch_shell_resolution(self):
        # Extract the exact manual OpenClaw command documented in INSTALL.md and test all branches
        openclaw_bin = self.dir / 'openclaw'
        skill_v040 = self.dir / 'oc_v040'
        (skill_v040 / 'scripts').mkdir(parents=True)
        (skill_v040 / 'SKILL.md').write_text('---\nname: pexo-agent\n---\n')
        (skill_v040 / 'scripts/pexo-configure.sh').write_text('#!/usr/bin/env bash\n')
        (skill_v040 / 'scripts/pexo-doctor.sh').write_text('#!/usr/bin/env bash\n')

        skill_old = self.dir / 'oc_0318'
        (skill_old / 'scripts').mkdir(parents=True)
        (skill_old / 'SKILL.md').write_text('---\nname: pexo-agent\n---\n')
        (skill_old / 'scripts/pexo-doctor.sh').write_text('#!/usr/bin/env bash\n')

        oc_log = self.dir / 'oc_calls.log'
        openclaw_bin.write_text(f'''#!/usr/bin/env python3
import json, os, sys
mode = os.environ['OC_MODE']
args = sys.argv[1:]
with open({str(oc_log)!r}, 'a') as f:
    f.write(' '.join(args) + '\\n')
if args[:2] == ['skills', 'info']:
    if mode == 'not_found':
        sys.stderr.write('Skill pexo-agent not found\\n')
        sys.exit(1)
    if mode == 'config_err':
        sys.stderr.write('Failed to parse openclaw.json\\n')
        sys.exit(1)
    if mode == 'wrong_owner':
        print(json.dumps({{'name': 'pexo-agent', 'baseDir': {str(skill_v040)!r}, 'clawhub': {{'ownerHandle': 'impostor', 'slug': 'pexo-video-agent'}}}}))
        sys.exit(0)
    base = {str(skill_v040)!r} if mode == 'installed_040' else {str(skill_old)!r}
    print(json.dumps({{'name': 'pexo-agent', 'baseDir': base, 'clawhub': {{'ownerHandle': 'pexo', 'slug': 'pexo-video-agent'}}}}))
    sys.exit(0)
if args[:2] == ['skills', 'install']:
    print(json.dumps({{'ok': True, 'targetDir': {str(skill_v040)!r}}}))
    sys.exit(0)
if args[:2] == ['skills', 'update']:
    print(json.dumps({{'ok': True, 'results': [{{'ok': True, 'targetDir': {str(skill_v040)!r}}}]}}))
    sys.exit(0)
sys.exit(2)
''')
        openclaw_bin.chmod(0o755)

        cmd = (
            'unset dir && info_out=$(openclaw skills info pexo-agent --json 2>&1) && info_rc=0 || info_rc=$?; '
            'if [ "$info_rc" -eq 0 ]; then '
            'if ! base=$(printf "%s" "$info_out" | jq -er \'select(.clawhub.ownerHandle == "pexo" and .clawhub.slug == "pexo-video-agent") | .baseDir\') || [ -z "$base" ]; then '
            'echo "Conflicting non-official pexo-agent skill source" >&2; false; '
            'elif [ -f "$base/scripts/pexo-configure.sh" ] && [ -f "$base/scripts/pexo-doctor.sh" ]; then dir="$base"; '
            'else dir=$(openclaw skills update @pexo/pexo-video-agent --json | jq -er \'select(.ok == true and .results[0].ok == true) | .results[0].targetDir\'); fi; '
            'elif printf "%s" "$info_out" | grep -qi "not found"; then '
            'dir=$(openclaw skills install @pexo/pexo-video-agent --json | jq -er \'select(.ok == true) | .targetDir\'); '
            'else printf "%s\\n" "$info_out" >&2; false; fi && '
            'test -n "${dir:-}" && test -f "$dir/SKILL.md" && test -f "$dir/scripts/pexo-configure.sh" && test -f "$dir/scripts/pexo-doctor.sh" && printf "%s" "$dir"'
        )

        # 1. Not installed -> info + install
        oc_log.unlink(missing_ok=True)
        r1 = subprocess.run(['bash', '-c', cmd], env={**self.env, 'OC_MODE': 'not_found'}, text=True, capture_output=True)
        self.assertEqual(r1.returncode, 0, r1.stderr)
        self.assertEqual(r1.stdout, str(skill_v040))
        self.assertEqual(oc_log.read_text().splitlines(), [
            'skills info pexo-agent --json',
            'skills install @pexo/pexo-video-agent --json',
        ])

        # 2. Installed 0.4.0 -> info ONLY (reuses baseDir, zero install/update calls!)
        oc_log.unlink(missing_ok=True)
        r2 = subprocess.run(['bash', '-c', cmd], env={**self.env, 'OC_MODE': 'installed_040'}, text=True, capture_output=True)
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertEqual(r2.stdout, str(skill_v040))
        self.assertEqual(oc_log.read_text().splitlines(), ['skills info pexo-agent --json'])

        # 3. Installed 0.3.18 (missing pexo-configure.sh) -> info + update
        oc_log.unlink(missing_ok=True)
        r3 = subprocess.run(['bash', '-c', cmd], env={**self.env, 'OC_MODE': 'installed_0318'}, text=True, capture_output=True)
        self.assertEqual(r3.returncode, 0, r3.stderr)
        self.assertEqual(r3.stdout, str(skill_v040))
        self.assertEqual(oc_log.read_text().splitlines(), [
            'skills info pexo-agent --json',
            'skills update @pexo/pexo-video-agent --json',
        ])

        # 4. Non-not-found CLI error or wrong owner -> stops non-zero
        for bad_mode in ('config_err', 'wrong_owner'):
            oc_log.unlink(missing_ok=True)
            r_bad = subprocess.run(['bash', '-c', 'set -e; ' + cmd], env={**self.env, 'OC_MODE': bad_mode}, text=True, capture_output=True)
            self.assertNotEqual(r_bad.returncode, 0)

    def test_repo_packaging_versions_permissions_sync_and_zero_invite_codes(self):
        # 1. Root VERSION and plugin manifests are 0.4.0
        self.assertEqual((ROOT / 'VERSION').read_text().strip(), '0.4.0')
        self.assertEqual(json.loads((ROOT / '.claude-plugin/marketplace.json').read_text())['metadata']['version'], '0.4.0')
        self.assertEqual(json.loads((ROOT / '.codex-plugin/plugin.json').read_text())['version'], '0.4.0')
        self.assertEqual(json.loads((ROOT / '.cursor-plugin/plugin.json').read_text())['version'], '0.4.0')

        # 2. All 14 client skills report version 0.4.0, have no requires.env, and match canonical SHA-256
        canonical_files = sorted((ROOT / 'skills/pexo-agent/scripts').glob('*')) + [
            ROOT / 'skills/pexo-agent/references/API.md',
            ROOT / 'skills/pexo-agent/references/SETUP-CHECKLIST.md',
            ROOT / 'skills/pexo-agent/references/TROUBLESHOOTING.md',
        ]
        canonical_hashes = {
            p.relative_to(ROOT / 'skills/pexo-agent'): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in canonical_files
        }
        for skill in CLIENT_SKILLS:
            skill_root = ROOT / 'skills' / skill
            ver_out = subprocess.run(
                ['python3', str(SYNC_SCRIPT), '--print-version', str(skill_root / 'SKILL.md')],
                text=True, capture_output=True, check=True,
            ).stdout.strip()
            self.assertEqual(ver_out, '0.4.0', f'{skill} version mismatch')
            self.assertFalse((skill_root / 'scripts/pexo-entitlements.sh').exists())
            skill_md_text = (skill_root / 'SKILL.md').read_text()
            self.assertNotIn('PEXO_API_KEY\n      bins:', skill_md_text)
            self.assertNotIn('https://pexo.ai/connect/openclaw', skill_md_text)
            for rel, digest in canonical_hashes.items():
                target = skill_root / rel
                self.assertTrue(target.exists(), f'missing {target}')
                self.assertEqual(hashlib.sha256(target.read_bytes()).hexdigest(), digest, f'drift in {target}')
                if target.suffix == '.sh':
                    self.assertTrue(bool(target.stat().st_mode & 0o111), f'{target} not executable')

        # 3. Zero deprecated invite codes across all 20 skills
        for skill_dir in sorted((ROOT / 'skills').iterdir()):
            if not skill_dir.is_dir():
                continue
            for file_path in skill_dir.rglob('*'):
                if not file_path.is_file() or 'node_modules' in file_path.parts:
                    continue
                content = file_path.read_text(encoding='utf-8', errors='ignore')
                for code in DEPRECATED_INVITE_CODES:
                    self.assertNotIn(code, content, f'Deprecated invite code {code} found in {file_path}')

        # 4. Zero test2 / test4 / test<N> / 5–120s cap literals across skills/, README.md, and INSTALL*
        checked_paths = [ROOT / 'README.md', ROOT / 'INSTALL.md', ROOT / 'INSTALL_FOR_AGENTS.md'] + [
            p for p in (ROOT / 'skills').rglob('*') if p.is_file() and 'node_modules' not in p.parts
        ]
        for file_path in checked_paths:
            lowered = file_path.read_text(encoding='utf-8', errors='ignore').lower()
            for forbidden in ('test2', 'test4', 'test<n>', '5–120', '5-120'):
                self.assertNotIn(forbidden, lowered, f'Forbidden literal {forbidden!r} found in {file_path}')

    def test_staging_base_url_and_isolated_pexo_config_end_to_end(self):
        prod_cfg = self.dir / 'home/.pexo/config'
        test4_cfg = self.dir / 'home/.pexo/config.test4'
        prod_cfg.parent.mkdir(parents=True, exist_ok=True)
        prod_original = f'# untouched production config\nPEXO_API_KEY="{SYNTHETIC_KEY}"\nPEXO_CLIENT="codex"\n'
        prod_cfg.write_text(prod_original)
        prod_cfg.chmod(0o600)

        # 1. Reject non-official / third-party / multi-level --base-url before touching disk
        for bad_url in (
            'https://evil.example.com',
            'https://pexo.ai.evil.com',
            'http://test4.pexo.ai',
            'https://test4.pexo.ai/api',
            'https://nested.sub.pexo.ai',
        ):
            r_bad = self.run_script(
                'pexo-configure.sh', '--stdin', '--client', 'claude-code', '--base-url', bad_url,
                env_overrides={'PEXO_CONFIG': str(test4_cfg)},
                stdin_text=SYNTHETIC_KEY_2 + '\n',
            )
            self.assertEqual(r_bad.returncode, 2, f'Expected exit 2 for {bad_url}')
            self.assertFalse(test4_cfg.exists())

        # 2. Reject conflicting exported PEXO_BASE_URL when --base-url is passed (exit 3)
        r_conflict = self.run_script(
            'pexo-configure.sh', '--stdin', '--client', 'claude-code', '--base-url=https://test4.pexo.ai',
            env_overrides={'PEXO_CONFIG': str(test4_cfg), 'PEXO_BASE_URL': 'https://pexo.ai'},
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(r_conflict.returncode, 3)
        self.assertFalse(test4_cfg.exists())

        # 3. Configure isolated config.test4 with --base-url https://test4.pexo.ai (no --allow-custom-base-url needed)
        r_ok = self.run_script(
            'pexo-configure.sh', '--stdin', '--client', 'claude-code', '--base-url', 'https://test4.pexo.ai/',
             '--json',
            env_overrides={'PEXO_CONFIG': str(test4_cfg)},
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(r_ok.returncode, 0, r_ok.stderr)
        summary = json.loads(r_ok.stdout)
        self.assertEqual(summary['configPath'], str(test4_cfg))
        self.assertEqual(summary['effectiveBaseUrl'], 'https://test4.pexo.ai')
        self.assertEqual(summary['client'], 'claude-code')
        self.assertEqual(stat.S_IMODE(test4_cfg.stat().st_mode), 0o600)
        self.assertIn('PEXO_BASE_URL="https://test4.pexo.ai"', test4_cfg.read_text())
        # Production ~/.pexo/config must remain 100% untouched!
        self.assertEqual(prod_cfg.read_text(), prod_original)

        # 4. Key rotation on config.test4 with --base-url succeeds, while running WITHOUT --base-url exits 3
        r_no_flag = self.run_script(
            'pexo-configure.sh', '--stdin',
            env_overrides={'PEXO_CONFIG': str(test4_cfg)},
            stdin_text=SYNTHETIC_KEY + '\n',
        )
        self.assertEqual(r_no_flag.returncode, 3)
        r_rotate = self.run_script(
            'pexo-configure.sh', '--stdin', '--client=openclaw', '--base-url=https://test4.pexo.ai',
            env_overrides={'PEXO_CONFIG': str(test4_cfg)},
            stdin_text=SYNTHETIC_KEY_2 + '\n',
        )
        self.assertEqual(r_rotate.returncode, 0, r_rotate.stderr)
        self.assertEqual(test4_cfg.read_text().count('PEXO_BASE_URL='), 1)
        self.assertEqual(prod_cfg.read_text(), prod_original)

        # 5. End-to-end script calls with PEXO_CONFIG=config.test4 hit https://test4.pexo.ai and build test4 projectUrl
        self.set_route('/', raw='ok', status=200)
        self.set_route('/api/biz/projects?page_size=1', {'code': 200, 'data': {'list': []}})
        self.set_route('/api/biz/projects', {'code': 200, 'data': {'projectId': 'proj_t4'}}, method='POST')
        self.set_route('/api/biz/projects/proj_t4', {'code': 200, 'data': {'projectId': 'proj_t4', 'agentRuntime': 'native'}})
        self.set_route(
            f'{NATIVE_CHAT}?projectId=proj_t4',
            {
                'revision': 2,
                'execution': {'executionId': 'exec_t4', 'projectId': 'proj_t4', 'status': 'paused'},
                'items': [
                    {
                        'kind': 'interaction', 'status': 'pending', 'executionId': 'exec_t4',
                        'payload': {'interaction': {
                            'kind': 'question', 'interactionId': 'i1',
                            'questions': [{'kind': 'text', 'questionId': 'q1', 'prompt': 'Q1?'}],
                        }},
                    },
                    {
                        'kind': 'interaction', 'status': 'pending', 'executionId': 'exec_t4',
                        'payload': {'interaction': {
                            'kind': 'question', 'interactionId': 'i2',
                            'questions': [{'kind': 'text', 'questionId': 'q2', 'prompt': 'Q2?'}],
                        }},
                    },
                ],
            },
        )
        doc_res = self.run_script('pexo-doctor.sh', '--json', env_overrides={'PEXO_CONFIG': str(test4_cfg)})
        self.assertEqual(doc_res.returncode, 0, doc_res.stderr)
        doc_json = json.loads(doc_res.stdout)
        self.assertTrue(doc_json['ok'])
        self.assertEqual(doc_json['baseUrl'], 'https://test4.pexo.ai')
        self.assertEqual(doc_json['configPath'], str(test4_cfg))

        create_res = self.run_script('pexo-project-create.sh', 'test4 smoke', env_overrides={'PEXO_CONFIG': str(test4_cfg)})
        self.assertEqual(create_res.returncode, 0, create_res.stderr)
        self.assertEqual(create_res.stdout.strip(), 'proj_t4')

        get_res = self.run_script('pexo-project-get.sh', 'proj_t4', env_overrides={'PEXO_CONFIG': str(test4_cfg)})
        self.assertEqual(get_res.returncode, 1)
        get_json = json.loads(get_res.stdout)
        self.assertEqual(get_json['projectUrl'], 'https://test4.pexo.ai/project/proj_t4')

        # 6. CONFIRM with sufficient == false and FAILED with INSUFFICIENT_CREDITS both attach topUpUrl
        self.set_route(
            f'{NATIVE_CHAT}?projectId=proj_t4',
            {'revision': 3, 'execution': {'executionId': 'exec_t4', 'projectId': 'proj_t4', 'status': 'completed'}, 'items': []},
        )
        self.set_route(
            '/api/biz/projects/proj_t4/executions/exec_t4/media-confirmation',
            {
                'code': 200,
                'data': {
                    'executionId': 'exec_t4',
                    'status': 'pending',
                    'quoteId': 'q_low',
                    'estimatedCredits': 400,
                    'availableCredits': 50,
                    'sufficient': False,
                    'sampleCredits': 0,
                },
            },
        )
        low_res = self.run_script('pexo-project-get.sh', 'proj_t4', env_overrides={'PEXO_CONFIG': str(test4_cfg)})
        self.assertEqual(low_res.returncode, 0, low_res.stderr)
        low_json = json.loads(low_res.stdout)
        self.assertEqual(low_json['nextAction'], 'CONFIRM')
        self.assertEqual(low_json['topUpUrl'], 'https://test4.pexo.ai/project/proj_t4?billing=credits')

        self.set_route(
            f'{NATIVE_CHAT}?projectId=proj_t4',
            {
                'revision': 4,
                'execution': {
                    'executionId': 'exec_t4',
                    'projectId': 'proj_t4',
                    'status': 'failed',
                    'error': {'code': 'INSUFFICIENT_CREDITS', 'message': 'Insufficient credits'},
                },
                'items': [],
            },
        )
        insuff_res = self.run_script('pexo-project-get.sh', 'proj_t4', env_overrides={'PEXO_CONFIG': str(test4_cfg)})
        self.assertEqual(insuff_res.returncode, 0, insuff_res.stderr)
        insuff_json = json.loads(insuff_res.stdout)
        self.assertEqual(insuff_json['nextAction'], 'FAILED')
        self.assertEqual(insuff_json['failureReason'], 'INSUFFICIENT_CREDITS')
        self.assertEqual(insuff_json['topUpUrl'], 'https://test4.pexo.ai/project/proj_t4?billing=credits')

        http_calls = [c for c in self.calls() if c['args'] != ['--version']]
        self.assertGreaterEqual(len(http_calls), 4)
        for call in http_calls:
            self.assertTrue(call['url'].startswith('https://test4.pexo.ai'), f"Leaked non-test4 URL: {call['url']}")


if __name__ == '__main__':
    unittest.main()
