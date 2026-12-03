#!/usr/bin/python3
"""Use Secret Service itself to test isolation, rather than trusting environment flags."""
import ctypes
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def probe():
    assert os.environ.get('DBUS_SESSION_BUS_ADDRESS'), 'Composer has no private D-Bus session'
    control = Path(os.environ['GNOME_KEYRING_CONTROL'])
    assert control.is_dir(), 'Missing private keyring control directory'
    secret = ctypes.CDLL('libsecret-1.so.0')
    secret.secret_schema_new.restype = ctypes.c_void_p
    secret.secret_schema_new.argtypes = [ctypes.c_char_p, ctypes.c_int]
    schema = secret.secret_schema_new(b'net.slothsoft.unity.integration', 0, None)
    error = ctypes.c_void_p()
    secret.secret_password_lookup_sync.restype = ctypes.c_void_p
    secret.secret_password_lookup_sync.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
    value = secret.secret_password_lookup_sync(schema, None, ctypes.byref(error), None)
    assert not error.value and not value, 'A previous job leaked its credential into this session'
    secret.secret_password_store_sync.restype = ctypes.c_int
    secret.secret_password_store_sync.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p,
                                                 ctypes.c_char_p, ctypes.c_void_p, ctypes.c_void_p]
    assert secret.secret_password_store_sync(schema, b'default', b'Unity integration probe',
                                             b'local-test-secret', None, ctypes.byref(error), None), 'Keyring is locked'
    assert not error.value
    value = secret.secret_password_lookup_sync(schema, None, ctypes.byref(error), None)
    assert value and not error.value and ctypes.string_at(value) == b'local-test-secret'
    secret.secret_password_free.argtypes = [ctypes.c_void_p]
    secret.secret_password_free(value)
    result = {'bus': os.environ['DBUS_SESSION_BUS_ADDRESS'], 'control': str(control),
              'arguments': sys.argv[1:], 'cwd': os.getcwd()}
    if os.environ.get('KEYRING_PROBE_RECORD'):
        Path(os.environ['KEYRING_PROBE_RECORD']).write_text(json.dumps(result))
    print(json.dumps(result), flush=True)
    if os.environ.get('KEYRING_PROBE_WAIT'):
        while True:
            time.sleep(0.1)
    return int(os.environ.get('KEYRING_PROBE_EXIT', '0'))


def exercise():
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        composer = root / 'composer'
        composer.symlink_to(Path(__file__).resolve())
        Path(__file__).chmod(0o755)
        env = dict(os.environ, PATH=directory + ':' + os.environ['PATH'])
        previous = None
        for scenario, expected in [('success', 0), ('failure', 7), ('cancel', 130), ('timeout', 124)]:
            record = root / (scenario + '.json')
            job_env = dict(env, KEYRING_PROBE_RECORD=str(record), UNITY_CALL_TIMEOUT='30')
            if scenario == 'failure':
                job_env['KEYRING_PROBE_EXIT'] = '7'
            if scenario in ('cancel', 'timeout'):
                job_env['KEYRING_PROBE_WAIT'] = '1'
            if scenario == 'timeout':
                job_env['UNITY_CALL_TIMEOUT'] = '5'
            process = subprocess.Popen(['unity', 'fixture', '', 'two words', '"quoted"'], env=job_env,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                deadline = time.monotonic() + 30
                while not record.exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.05)
                if scenario == 'cancel' and record.exists():
                    process.send_signal(signal.SIGTERM)
                output, errors = process.communicate(timeout=40)
                assert process.returncode == expected, (scenario, process.returncode, output, errors)
                result = json.loads(record.read_text())
                assert result['arguments'] == ['exec', 'unity-command', '--', 'fixture', '', 'two words', '"quoted"']
                assert result['cwd'] == os.getcwd()
                assert not Path(result['control']).exists(), 'Private keyring storage survived the job'
                if previous:
                    assert result['bus'] != previous['bus'] and result['control'] != previous['control']
                previous = result
                print(scenario + ': private unlocked keyring and cleanup passed', flush=True)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()


if __name__ == '__main__':
    if sys.argv[1:] == ['exercise']:
        exercise()
    else:
        sys.exit(probe())
