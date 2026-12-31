"""Exercise the installed shell client against HTTP fixtures, without cloud credentials."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from threading import Thread
import unittest
from typing import Any, Literal, overload

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / 'skills/pexo-agent/scripts'
AT = '2026-11-16T00:00:00Z'
EXECUTION = {'executionId': 'execution', 'projectId': 'project', 'status': 'completed'}
NATIVE_CHAT = '/api/chat/native'
QUOTE_PATH = '/api/biz/projects/project/executions/execution/media-confirmation'


def message(text, role='assistant', **extra):
    return {'kind': 'message', 'status': 'completed', 'executionId': 'execution',
            'payload': {'role': role, 'message': {'content': [{'type': 'text', 'text': text}], **extra}}}


def tool(name, data, assets=(), **extra):
    return {'kind': 'tool', 'status': 'completed', 'executionId': 'execution',
            'payload': {'call': {'name': name}, 'result': {
                'structuredContent': data, 'content': [
                    {'type': 'resource_link', 'uri': 'asset://' + asset} for asset in assets], **extra}}}


class ClientTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.fixture = self.dir / 'responses.json'
        self.requests = self.dir / 'requests.jsonl'
        self.routes = {}
        curl = self.dir / 'curl'
        curl.write_text('''#!/usr/bin/env python3
import sys, os, json
from pathlib import Path
from urllib.parse import urlsplit
args=sys.argv[1:]
def value(flag, default=None): return args[args.index(flag)+1] if flag in args else default
url=urlsplit(args[-1]); path=url.path+('?' + url.query if url.query else '')
method=value('-X','GET'); body=value('-d')
with open(os.environ['TEST_REQUESTS'],'a') as f:
 f.write(json.dumps({'method':method,'path':path,'max_time':value('--max-time'),
                     'connect_timeout':value('--connect-timeout'),
                     'header':value('-H') if method=='PUT' else None,'body':json.loads(body) if body else None})+'\\n')
if method == 'PUT' and url.hostname == '127.0.0.1' and os.environ.get('TEST_PUT_CURL'):
 os.execv(os.environ['TEST_PUT_CURL'], ['curl', '-q', '--noproxy', '*', *args])
routes=json.loads(Path(os.environ['TEST_RESPONSES']).read_text())
response=routes.get(method+' '+path, {'status':404,'body':{'error':'unexpected fixture request '+path}})
body=response.get('raw',json.dumps(response.get('body',{})))
if value('-D'):
 Path(value('-D')).write_text(f"HTTP/2 {response.get('status',200)}\\r\\n"
                             f"Content-Type: {response.get('content_type','application/json')}\\r\\n\\r\\n")
if value('-o'): Path(value('-o')).write_text(body)
else: print(body)
if value('-w'): print(response.get('status',200),end='')
sys.exit(response.get('exit',0))
''')
        curl.chmod(0o755)
        self.env = {**os.environ, 'PATH': str(self.dir) + os.pathsep + os.environ['PATH'],
                    'PEXO_CONFIG': '/dev/null', 'PEXO_BASE_URL': 'https://pexo.ai',
                    'PEXO_API_KEY': 'sk-fixture-only', 'PEXO_TMP_DIR': str(self.dir / 'downloads'),
                    'TEST_RESPONSES': str(self.fixture),
                    'TEST_REQUESTS': str(self.requests)}

    def response(self, path, body, method='GET', status=200, **extra):
        self.routes[method + ' ' + path] = {'status': status, 'body': body, **extra}

    def project(self, pid='project', **fields):
        self.response(f'/api/biz/projects/{pid}', {'code': 200, 'data': {'projectId': pid, **fields}})

    def native_project(self):
        self.project(agentRuntime='native', executionStatus='WRONG_LEGACY_STATUS')

    def state(self, items, status='completed', **extra):
        self.native_project()
        self.response(f'{NATIVE_CHAT}?projectId=project', {'revision': 1, 'items': items,
                      'execution': {**EXECUTION, 'status': status}, **extra})
        self.response(QUOTE_PATH, {'code': 200, 'data': None})

    def legacy_sse(self):
        self.response('/api/chat', {}, 'POST', raw=': stream opened\n\n', content_type='text/event-stream')

    def legacy_quote(self, **extra):
        self.project(agentRuntime='legacy', executionStatus='CONFIRM_REQUIRED')
        self.response('/api/biz/projects/project/history?page=1&page_size=1&sort_order=DESC',
                      {'messages': [{'role': 'ASSISTANT', 'content': {'event': 'billing_confirmation', 'data': {
                          'confirmation_id': 'legacy-quote', 'confirmation_mode': 'always', 'sufficient': True,
                          'estimated_credits': 12, 'available_credits': 30,
                          'tool_call_ids': ['call'], 'items': [{'tool_call_id': 'call', 'tool_name': 'video_generate'}],
                          **extra,
                      }}}]})


    @overload
    def run_client(self, command: str, *args: str, ok: Literal[True] = True) -> dict[str, Any]: ...

    @overload
    def run_client(self, command: str, *args: str, ok: Literal[False]) -> subprocess.CompletedProcess[str]: ...

    def run_client(self, command, *args, ok=True):
        self.fixture.write_text(json.dumps(self.routes))
        result = subprocess.run(['bash', str(CLIENT / command), *args], env=self.env, text=True, capture_output=True)
        if ok:
            self.assertEqual(result.returncode, 0, result.stderr)
            return json.loads(result.stdout)
        self.assertNotEqual(result.returncode, 0)
        return result

    def calls(self):
        return [json.loads(line) for line in self.requests.read_text().splitlines()] if self.requests.exists() else []

    def upload_routes(self, upload_url='https://storage.invalid/put'):
        prefix = '/api/biz/projects/project/assets/'
        self.response(prefix+'upload-credential', {'data': {
            'assetId': 'a_12345678', 'storagePath': 'folder/file',
            'uploadUrl': upload_url}, 'code': 200}, 'POST')
        self.response('/put', {}, 'PUT')
        self.response(prefix+'a_12345678/finalize', {}, 'POST')

    def upload(self, path):
        self.fixture.write_text(json.dumps(self.routes))
        result = subprocess.run(['bash', str(CLIENT / 'pexo-upload.sh'), 'project', str(path)],
                                env=self.env, text=True, capture_output=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'a_12345678')

    def test_upload_literal_paths_with_real_curl(self):
        # Only the API calls are mocked: curl itself can expand --upload-file.
        received = []

        class Handler(BaseHTTPRequestHandler):
            def do_PUT(self):
                received.append(self.rfile.read(int(self.headers['Content-Length'])))
                self.send_response(200)
                self.end_headers()

            def log_message(self, *args):
                pass

        curl = shutil.which('curl')
        self.assertIsNotNone(curl)
        self.env['TEST_PUT_CURL'] = curl
        server = HTTPServer(('127.0.0.1', 0), Handler)
        self.addCleanup(server.server_close)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        self.upload_routes(f'http://127.0.0.1:{server.server_port}/put')
        (self.dir / 'va.csv').write_bytes(b'neighbor a')
        (self.dir / 'vb.csv').write_bytes(b'neighbor b')
        for name in ('v{a,b}.csv', '报价[修订版].pdf'):
            with self.subTest(name=name):
                received.clear()
                path = self.dir / name
                path.write_bytes(b'only selected bytes' + name.encode())
                self.upload(path)
                self.assertEqual(received, [path.read_bytes()])
                self.assertEqual(self.calls()[-1]['body']['file_name'], name)

    def test_upload_timeout_is_independent_of_api_timeout(self):
        self.upload_routes()
        path = self.dir / 'clip.mp4'
        path.write_bytes(b'video')
        self.env.pop('PEXO_UPLOAD_TIMEOUT', None)
        self.env.update(PEXO_CONNECT_TIMEOUT='7', PEXO_REQUEST_TIMEOUT='31')
        config = self.dir / 'config'
        self.env['PEXO_CONFIG'] = str(config)
        for configured, override, expected in [(None, None, '1800'), ('900', None, '900'),
                                               ('900', '1200', '1200')]:
            with self.subTest(configured=configured, override=override):
                if configured:
                    config.write_text(f'PEXO_UPLOAD_TIMEOUT={configured}\n')
                if override:
                    self.env['PEXO_UPLOAD_TIMEOUT'] = override
                self.upload(path)
                calls = self.calls()[-3:]
                self.assertEqual([c['max_time'] for c in calls], ['31', expected, '31'])
                self.assertEqual([c['connect_timeout'] for c in calls], ['7'] * 3)

    def test_document_upload_and_media_compatibility(self):
        self.upload_routes()
        office = 'application/vnd.openxmlformats-officedocument.'
        types = {'PDF': 'application/pdf', 'ppt': 'application/vnd.ms-powerpoint',
                 'pptx': office+'presentationml.presentation', 'doc': 'application/msword',
                 'docx': office+'wordprocessingml.document', 'xlsx': office+'spreadsheetml.sheet',
                 'txt': 'text/plain', 'md': 'text/markdown', 'csv': 'text/csv'}
        for ext in [*types, 'png', 'mp4', 'mp3']:
            with self.subTest(ext=ext):
                path = self.dir / ('测试 "sample".' + ext)
                path.write_bytes(b'fixture')
                if ext == 'PDF':
                    with path.open('r+b') as file:
                        file.truncate(50*1024*1024)
                self.upload(path)
                start, put, finish = self.calls()[-3:]
                self.assertEqual(start['body'], {'file_name': path.name, 'file_size': path.stat().st_size})
                self.assertEqual(put['method'], 'PUT')
                expected = {'png':'IMAGE', 'mp3':'AUDIO', 'mp4':'VIDEO'}.get(ext, 'FILE')
                self.assertEqual(finish['body']['asset_type'], expected)
                if ext in types:
                    self.assertEqual(put['header'], 'Content-Type: '+types[ext])
                    self.assertEqual(finish['body']['mime_type'], types[ext])

    def test_invalid_or_oversized_documents_stop_before_network(self):
        for name, size in [('big.docx', 50*1024*1024+1), ('empty.pdf', 0), ('legacy.xls', 1)]:
            path = self.dir / name
            with path.open('wb') as file:
                file.truncate(size)
            self.run_client('pexo-upload.sh', 'project', str(path), ok=False)
        self.assertEqual(self.calls(), [])

    def test_document_message_both_protocols(self):
        self.native_project()
        self.project('old', agentRuntime='legacy')
        self.legacy_sse()
        self.response(NATIVE_CHAT, EXECUTION, 'POST', 202)
        tag = '<original-file>a_12345678</original-file>'
        text = 'Read this ' + tag + tag
        self.run_client('pexo-chat.sh', 'old', text)
        self.run_client('pexo-chat.sh', 'project', text)
        legacy, native = self.posts()
        self.assertEqual(legacy['body']['native_inputs']['text'], text)
        self.assertEqual(native['body']['message']['content'], [
            {'type': 'text', 'text': text}, {'type': 'asset', 'assetId': 'a_12345678'}])

    def test_native_admission_preserves_words_assets_choice_and_identity(self):
        self.native_project()
        self.response(NATIVE_CHAT, EXECUTION, 'POST', 202)
        text = 'Use <original-image>a_reference</original-image> exactly as uploaded.'
        result = self.run_client('pexo-chat.sh', 'project', text, '--choice', 'a_chosen', '--request-id', 'retry-me')
        self.assertEqual(result['executionId'], 'execution')
        self.assertEqual([(c['method'], c['path']) for c in self.calls()],
                         [('GET', '/api/biz/projects/project'), ('POST', NATIVE_CHAT)])
        body = self.calls()[-1]['body']
        self.assertEqual(body['requestId'], 'retry-me')
        self.assertEqual(body['message']['messageId'], 'retry-me')
        self.assertEqual(body['message']['content'], [
            {'type': 'text', 'text': text}, {'type': 'asset', 'assetId': 'a_chosen'},
            {'type': 'asset', 'assetId': 'a_reference'}])
        self.assertEqual(body['message']['billingPolicy'], 'always')
        self.assertNotIn('native_inputs', body)

    def test_uncertain_admission_exposes_identity_without_automatic_retry(self):
        self.native_project()
        self.response(NATIVE_CHAT, {}, 'POST', 200, exit=18)
        result = self.run_client('pexo-chat.sh', 'project', 'hello', '--request-id', 'retry-me', ok=False)
        self.assertIn('retry-me', result.stderr)
        self.assertEqual([c['path'] for c in self.posts()], [NATIVE_CHAT])
        self.response(NATIVE_CHAT, EXECUTION, 'POST', 202)
        self.run_client('pexo-chat.sh', 'project', 'hello', '--request-id', 'retry-me')
        self.assertEqual(self.posts()[0], self.posts()[1])

    def posts(self):
        return [c for c in self.calls() if c['method'] == 'POST']

    def test_native_http_failures_and_invalid_receipts_do_not_fall_back(self):
        self.native_project()
        failures = [(404, {}), (409, {'error': 'project_runtime_mismatch'}),
                    (200, {'old': 'shape'}), (200, {**EXECUTION, 'projectId': 'another'})]
        for status, body in failures:
            self.response(NATIVE_CHAT, body, 'POST', status)
            self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
        self.assertEqual([request['path'] for request in self.posts()], [NATIVE_CHAT] * len(failures))

    def test_bad_metadata_never_dispatches(self):
        path = '/api/biz/projects/project'
        for status, body in [(403, {}), (200, {'projectId': 'other'}),
                             (200, {'projectId': 'project', 'agentRuntime': 'unknown'}),
                             (200, {'projectId': 'project', 'agentRuntime': False})]:
            self.response(path, body, status=status)
            self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
            self.run_client('pexo-project-get.sh', 'project', ok=False)
        self.response(path, {}, raw='')
        self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
        self.assertTrue(all(c['path'] == path for c in self.calls()))

    def test_missing_api_key_stops_before_metadata_lookup(self):
        self.env['PEXO_API_KEY'] = ''
        result = self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
        self.assertIn('Missing required config', result.stderr)
        self.assertEqual(self.calls(), [])

    def test_single_client_uses_legacy_and_native_for_different_projects(self):
        self.project('old')  # Pre-rollout API does not include agentRuntime.
        self.native_project()
        self.legacy_sse()
        self.response(NATIVE_CHAT, EXECUTION, 'POST', 202)
        text = 'Use <original-image>01ARZ3NDEKTSV4RRFFQ69G5FAV</original-image> exactly.'
        old = self.run_client('pexo-chat.sh', 'old', text, '--choice', 'preview')
        new = self.run_client('pexo-chat.sh', 'project', 'Hello')
        self.assertEqual(old['status'], 'submitted')
        self.assertNotIn('requestId', old)
        self.assertEqual(new['executionId'], 'execution')
        legacy, native = self.posts()
        self.assertEqual(legacy['path'], '/api/chat')
        self.assertEqual(legacy['body']['project_id'], 'old')
        self.assertEqual(legacy['body']['native_inputs'], {'text': text})
        self.assertEqual(legacy['body']['choices'], {'preview_id': 'preview'})
        self.assertEqual(native['path'], NATIVE_CHAT)

    def test_legacy_lost_ack_never_retries_or_accepts_native_retry_flag(self):
        self.project(agentRuntime='legacy')
        self.response('/api/chat', {}, 'POST', 200, exit=28, raw='', content_type='text/event-stream')
        result = self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
        self.assertIn('check project state', result.stderr)
        self.run_client('pexo-chat.sh', 'project', 'hello', '--request-id', 'unsafe', ok=False)
        self.assertEqual([c['path'] for c in self.posts()], ['/api/chat'])

    def test_legacy_runtime_conflict_does_not_fall_back(self):
        self.project(agentRuntime='legacy')
        self.response('/api/chat', {'error': 'project_runtime_mismatch'}, 'POST', 409)
        result = self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
        self.assertIn('project_runtime_mismatch', result.stderr)
        self.assertEqual([c['path'] for c in self.posts()], ['/api/chat'])

    def test_legacy_full_history_and_deliverable(self):
        self.project(agentRuntime='legacy', executionStatus='INTERRUPTED', serviceStatus='IDLE')
        turn = {'role': 'USER', 'content': {'native_inputs': {'text': 'make a video'}}}
        final = {'role': 'ASSISTANT', 'content': {'event': 'final_video', 'data': {'final_video_id': 'film'}}}
        self.response('/api/biz/projects/project/history?page=1&page_size=50&sort_order=DESC',
                      {'messages': [final], 'hasMore': True})
        self.response('/api/biz/projects/project/history?page=2&page_size=50&sort_order=DESC', [turn])
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'DELIVER')
        self.assertEqual(result['recentMessages'][-1]['assetId'], 'film')
        self.response('/api/biz/projects/project/history?page=1&page_size=200&sort_order=ASC', [turn, final])
        full = self.run_client('pexo-project-get.sh', 'project', '--full-history')
        self.assertEqual(full['recentMessages'], result['recentMessages'])
        self.assertFalse(any(c['path'].startswith('/api/chat') for c in self.calls()))

    def test_legacy_sse_approval_uses_exact_current_confirmation(self):
        self.legacy_quote()
        self.legacy_sse()
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'CONFIRM')
        self.assertEqual(result['confirmation']['confirmation_id'], 'legacy-quote')
        self.run_client('pexo-billing-confirm.sh', 'project', 'legacy-quote', ok=False)
        self.run_client('pexo-billing-confirm.sh', 'project', 'stale', '--user-approved', ok=False)
        self.assertEqual(self.posts(), [])
        self.run_client('pexo-billing-confirm.sh', 'project', 'legacy-quote', '--user-approved')
        self.assertEqual(len(self.posts()), 1)
        post = self.posts()[0]
        self.assertEqual(post['path'], '/api/chat')
        self.assertEqual(post['body']['action'], 'billing_confirm')
        self.assertEqual(post['body']['billing_confirmation_response'],
                         {'decision': 'approve', 'confirmation_id': 'legacy-quote'})

    def test_legacy_new_message_cancels_exact_previous_quote(self):
        self.legacy_quote()
        self.legacy_sse()
        blocked = self.run_client('pexo-chat.sh', 'project', 'Make it shorter', ok=False)
        self.assertIn('--cancel-pending-confirmation', blocked.stderr)
        self.run_client('pexo-chat.sh', 'project', 'Make it shorter', '--cancel-pending-confirmation', 'stale-quote', ok=False)
        self.assertEqual(self.posts(), [])
        submitted = self.run_client('pexo-chat.sh', 'project', 'Make it shorter', '--cancel-pending-confirmation', 'legacy-quote')
        self.assertEqual(submitted['cancelledConfirmationId'], 'legacy-quote')
        self.assertEqual(self.posts()[0]['body']['billing_confirmation_response'],
                         {'decision': 'cancel', 'confirmation_id': 'legacy-quote', 'tool_call_ids': ['call'],
                          'items': [{'tool_call_id': 'call', 'tool_name': 'video_generate'}]})

    def test_confirmation_arguments_cannot_cross_protocols(self):
        self.native_project()
        self.run_client('pexo-billing-confirm.sh', 'project', 'legacy-quote', '--user-approved', ok=False)
        self.project(agentRuntime='legacy')
        self.run_client('pexo-billing-confirm.sh', 'project', 'execution', 'quote', '--user-approved', ok=False)
        self.assertTrue(all(c['path'] == '/api/biz/projects/project' for c in self.calls()))

    def test_completed_text_is_respond_not_forever_wait(self):
        self.state([message('Hello')])
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'RESPOND')
        self.assertEqual(result['recentMessages'][0]['text'], 'Hello')
        self.assertNotIn('executionStatus', result)

    def test_generated_files_stay_internal_until_explicitly_shown(self):
        self.state([tool('mcp__media-orchestrator__get_job', {'status': 'succeeded'}, ['internal']),
                    tool('show_files', {'type': 'attachments'}, ['image', 'audio']),
                    tool('show_files', {'type': 'attachments', 'mode': 'select'}, ['z', 'a', 'z'])])
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual([m['event'] for m in result['recentMessages']], ['attachment', 'choices'])
        self.assertNotIn('internal', json.dumps(result))
        self.assertEqual(result['recentMessages'][1]['assetIds'], ['z', 'a'])

    def test_failed_display_and_non_deliverable_publication_do_not_deliver(self):
        self.state([tool('show_files', {'type': 'attachments'}, ['bad'], isError=True),
                    tool('publish_file', {'assetId': 'intermediate', 'mediaType': 'video', 'purpose': 'asset'})])
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'RESPOND')
        self.assertEqual(result['recentMessages'], [])

    def test_final_video_delivery(self):
        self.state([tool('publish_file', {'assetId': 'film', 'mediaType': 'video', 'purpose': 'deliverable'})])
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'DELIVER')
        self.assertEqual(result['recentMessages'][0]['assetId'], 'film')

    def test_current_deliver_tool_yields_the_asset_to_download(self):
        self.state([tool('show_files', {'type': 'attachments', 'mode': 'deliver', 'files': [
            {'assetId': 'film', 'mediaType': 'video', 'purpose': 'deliverable'},
        ]}, ['film'])])
        status = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(status['nextAction'], 'DELIVER')
        asset_id = status['recentMessages'][0]['assetId']
        path = '/api/biz/projects/project/assets/film'
        self.response(path, {'fileName': 'film.mp4', 'assetStatus': 'FINAL'})
        url = 'https://storage.example/film.mp4?signature=fixture'
        self.response(path + '/download-url?remove_watermark=true', {'url': url, 'withWatermark': False})
        self.response('/film.mp4?signature=fixture', {}, raw='video fixture')
        asset = self.run_client('pexo-asset-get.sh', 'project', asset_id)
        self.assertEqual(Path(asset['localPath']).read_text(), 'video fixture')
        self.assertEqual(asset['url'], url)

    def test_cursor_pagination_preserves_the_user_turn_across_continuations(self):
        self.state([message('internal', 'user', purpose='media_completion'), message('finished')], nextBefore=42)
        self.response(f'{NATIVE_CHAT}?projectId=project&before=42', {
            'items': [message('start', 'user'), message('approved', 'user', purpose='media_confirmation')],
            'nextHistoryCursor': 'still-older'})
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual([m['text'] for m in result['recentMessages']], ['start', 'finished'])
        self.assertEqual(len(self.calls()), 4)

    def test_full_history_reads_all_native_pages(self):
        self.state([message('new', 'user')], nextHistoryCursor='older')
        self.response(f'{NATIVE_CHAT}?projectId=project&historyCursor=older', {'items': [message('old')]})
        result = self.run_client('pexo-project-get.sh', 'project', '--full-history')
        self.assertEqual([m['text'] for m in result['recentMessages']], ['old', 'new'])

    def test_history_crosses_native_and_legacy_page_boundary(self):
        self.state([message('new', 'user')], nextBefore=20)
        self.response(f'{NATIVE_CHAT}?projectId=project&before=20', {
            'items': [message('old')], 'historicalMessages': [{'messageId': 'legacy-new'}],
            'nextHistoryCursor': 'older/1'})
        self.response(f'{NATIVE_CHAT}?projectId=project&historyCursor=older%2F1', {
            'items': [], 'historicalMessages': [{'messageId': 'legacy-old'}]})
        result = self.run_client('pexo-project-get.sh', 'project', '--full-history')
        self.assertEqual([m['text'] for m in result['recentMessages']], ['old', 'new'])
        self.assertEqual([m['messageId'] for m in result['historicalMessages']], ['legacy-old', 'legacy-new'])

    def test_approval_requires_explicit_flag_before_network(self):
        self.run_client('pexo-billing-confirm.sh', 'project', 'execution', 'quote', ok=False)
        self.assertEqual(self.calls(), [])

    def test_failure_never_requests_automatic_reconnect(self):
        self.state([], status='recovery_required')
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'FAILED')
        self.assertFalse(any(c['method'] == 'POST' for c in self.calls()))

    def quote(self, **extra):
        return {'executionId': 'execution', 'status': 'pending', 'quoteId': 'quote',
                'estimatedCredits': 10, 'availableCredits': 20, 'sufficient': True, **extra}

    def test_pending_media_returns_exact_quote_without_approving(self):
        self.state([tool('mcp__media-orchestrator__video_generate', {'status': 'submitted'})])
        self.response('/api/biz/projects/project/executions/execution/media-confirmation', {'data': self.quote(), 'code': 200})
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'CONFIRM')
        self.assertEqual(result['confirmation']['quoteId'], 'quote')
        self.assertFalse(any(c['method'] == 'POST' for c in self.calls()))

    def test_empty_pending_quote_is_not_approvable(self):
        self.state([])
        self.response(QUOTE_PATH, self.quote(quoteId=''))
        result = self.run_client('pexo-project-get.sh', 'project')
        self.assertEqual(result['nextAction'], 'WAIT')
        self.run_client('pexo-billing-confirm.sh', 'project', 'execution', '', '--user-approved', ok=False)
        self.assertEqual(self.posts(), [])

    def test_confirmation_permission_failure_is_not_hidden(self):
        self.state([tool('mcp__media-orchestrator__video_generate', {'status': 'awaiting_confirmation'})])
        self.response('/api/biz/projects/project/executions/execution/media-confirmation', {'error': 'INVALID_TOKEN'}, status=401)
        result = self.run_client('pexo-project-get.sh', 'project', ok=False)
        self.assertIn('401', result.stderr)

    def test_only_exact_affordable_pending_quote_can_be_approved(self):
        self.state([])
        path = QUOTE_PATH
        for quote in [self.quote(quoteId='changed'), self.quote(status='approved'), self.quote(sufficient=False)]:
            self.response(path, quote)
            self.run_client('pexo-billing-confirm.sh', 'project', 'execution', 'quote', '--user-approved', ok=False)
        self.assertFalse(any(c['method'] == 'POST' for c in self.calls()))
        self.response(path, self.quote())
        self.response(path, self.quote(status='approved'), 'POST')
        self.run_client('pexo-billing-confirm.sh', 'project', 'execution', 'quote', '--user-approved')
        self.assertEqual(self.calls()[-1]['body'], {'quoteId': 'quote', 'approve': True})

    def test_decline_is_possible_when_credits_are_insufficient(self):
        self.state([])
        path = QUOTE_PATH
        self.response(path, self.quote(sufficient=False))
        self.response(path, self.quote(status='declined'), 'POST')
        self.run_client('pexo-billing-confirm.sh', 'project', 'execution', 'quote', '--decline')
        self.assertEqual(self.calls()[-1]['body'], {'quoteId': 'quote', 'approve': False})

    def test_untrusted_api_origin_is_rejected_before_http(self):
        self.env['PEXO_BASE_URL'] = 'https://example.com'
        self.run_client('pexo-chat.sh', 'project', 'hello', ok=False)
        self.assertEqual(self.calls(), [])


if __name__ == '__main__':
    unittest.main()
