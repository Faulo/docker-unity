"""Verify CLI activation precedes the first real Editor invocation, without logging credentials."""
import json
import os
import subprocess
from pathlib import Path

assert all(os.environ.get(name) for name in ('UNITY_CREDENTIALS_USR', 'UNITY_CREDENTIALS_PSW',
                                            'EMAIL_CREDENTIALS_USR', 'EMAIL_CREDENTIALS_PSW')), 'CI credentials are required'
license_root = Path('/root/.local/share/unity3d')
assert not list(license_root.rglob('*.ulf')), 'The container must start without a Personal license'
cli = Path('/usr/lib/unityhub/resources/unity')
real_cli = cli.with_name('unity.integration-real')
cli.rename(real_cli)
cli.write_text('''#!/usr/bin/python3
import json, os, subprocess, sys
from pathlib import Path
args = sys.argv[1:]
code = subprocess.call(['/usr/lib/unityhub/resources/unity.integration-real', *args])
with open('/tmp/licensing-events.jsonl', 'a') as events:
    events.write(json.dumps({'operation': args[:2], 'exit': code}) + '\\n')
sys.exit(code)
''')
cli.chmod(0o755)
created = subprocess.run(['unity', 'empty-project', '/tmp/licensing-project', '2022.3.62f3'],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=1000)
assert created.returncode == 0, 'Could not create the licensing fixture project'
assert Path('/tmp/licensing-events.jsonl').is_file(), 'The installed backend never invoked the bundled Unity CLI'
script = Path('/tmp/licensing-project/Assets/Editor/LicensingProbe.cs')
script.parent.mkdir(parents=True, exist_ok=True)
script.write_text('''public static class LicensingProbe {
    public static void Run() {
        System.IO.File.WriteAllText("/tmp/licensing-editor-ran", "passed");
        UnityEditor.EditorApplication.Exit(0);
    }
}
''')
result = subprocess.run(['unity', 'method', '/tmp/licensing-project', 'LicensingProbe.Run'],
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=1000)
assert result.returncode == 0, 'First batchmode Editor run failed (exit %s)' % result.returncode
events = [json.loads(line) for line in Path('/tmp/licensing-events.jsonl').read_text().splitlines()]
assert any(event['operation'] == ['auth', 'login'] and event['exit'] == 0 for event in events), 'CLI sign-in did not succeed'
assert any(event['operation'] == ['license', 'activate'] and event['exit'] == 0 for event in events), 'CLI Personal activation did not succeed'
assert '-createManualActivationFile' not in result.stdout, 'Manual fallback masked a failed CLI activation'
assert Path('/tmp/licensing-editor-ran').read_text() == 'passed', 'Editor did not execute the batchmode method'
print('Fresh CLI sign-in, Personal activation and first batchmode Editor run passed')
