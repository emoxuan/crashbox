"""等 CI 跑完；排队超时（runner 未分配）自动重跑。

判据：失败 run 的 job 同时满足
    conclusion == 'cancelled'
    runner_name 为空
    steps 数量 == 0
→ 是 GitHub 没给 macOS runner，不是代码问题。

用法：python Tools/ci_wait.py [sha前缀] [最多重试]
"""
import json
import ssl
import subprocess
import sys
import time
import urllib.request

try:
    import certifi
    SSL_CTX = ssl.create_default_context(cafile=certifi.where())
except ImportError:
    SSL_CTX = ssl.create_default_context()

REPO = 'emoxuan/crashbox'
API = 'https://api.github.com'


def _token():
    out = subprocess.run(['git', 'credential', 'fill'],
                         input='protocol=https\nhost=github.com\n\n',
                         capture_output=True, text=True).stdout
    for line in out.splitlines():
        if line.startswith('password='):
            return line[len('password='):]
    raise SystemExit('拿不到 GitHub token')


HDR = {'Authorization': 'token ' + _token(), 'User-Agent': 'dsh',
       'Accept': 'application/vnd.github+json'}


def _req(url, method='GET'):
    data = b'{"enable_debug_logging":false}' if method == 'POST' else None
    req = urllib.request.Request(url, headers=HDR, method=method, data=data)
    if data:
        req.add_header('Content-Type', 'application/json')
    with urllib.request.urlopen(req, timeout=40, context=SSL_CTX) as r:
        body = r.read()
        return json.loads(body) if body else None


def find_run(sha):
    runs = _req(API + '/repos/%s/actions/runs?per_page=20' % REPO)['workflow_runs']
    if sha in ('HEAD', ''):
        return runs[0] if runs else None
    for r in runs:
        if r['head_sha'].startswith(sha):
            return r
    return None


def queue_timeout(run):
    jobs = _req(run['jobs_url'])['jobs']
    for j in jobs:
        if (j.get('conclusion') == 'cancelled'
                and not j.get('runner_name')
                and len(j.get('steps') or []) == 0):
            return True
    return False


def wait(run, limit=1800):
    waited = 0
    while run['status'] != 'completed' and waited < limit:
        time.sleep(20)
        waited += 20
        run = _req(API + '/repos/%s/actions/runs/%d' % (REPO, run['id']))
        if waited % 180 == 0:
            print('  %ds %s' % (waited, run['status']))
    return run


def main():
    sha = sys.argv[1] if len(sys.argv) > 1 else 'HEAD'
    retries = int(sys.argv[2]) if len(sys.argv) > 2 else 8

    for attempt in range(retries + 1):
        run = find_run(sha)
        if run is None:
            print('找不到 %s 的 run' % sha)
            return 1

        print('run %d (%s) %s' % (run['id'], run['head_sha'][:7], run['status']))
        run = wait(run)
        print('结果: %s' % run['conclusion'])

        if run['conclusion'] == 'success':
            print('构建成功')
            return 0

        if queue_timeout(run):
            print('  → 排队超时，重跑第 %d 次' % (attempt + 1))
            _req(API + '/repos/%s/actions/runs/%d/rerun' % (REPO, run['id']), 'POST')
            time.sleep(25)
            continue

        for j in _req(run['jobs_url'])['jobs']:
            print('  job %s: %s' % (j['name'], j.get('conclusion')))
            for s in (j.get('steps') or []):
                if s.get('conclusion') == 'failure':
                    print('    X %s' % s['name'])
        return 1

    print('重试 %d 次仍未成功' % retries)
    return 1


if __name__ == '__main__':
    sys.exit(main())
