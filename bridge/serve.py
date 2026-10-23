#!/usr/bin/env python3
"""Local P2 Pro relay. Uses the Mac as USB host; does not imply direct iPhone USB support."""
import argparse
import hmac
import http.server
import pathlib
import secrets
import subprocess
import tempfile
import time
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parents[1]

def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument('--lan', action='store_true', help='Allow a phone on your trusted LAN to connect using the printed access token')
    args.add_argument('--port', type=int, default=8765)
    options = args.parse_args()
    token = secrets.token_urlsafe(24)
    with tempfile.TemporaryDirectory(prefix='p2pro-') as folder:
        frame = pathlib.Path(folder) / 'latest.yuyv'
        log = open(pathlib.Path(folder) / 'capture.log', 'w+')
        capture = subprocess.Popen([str(ROOT/'research/.build/capture_probe'), str(frame), '--stream'], stdout=log, stderr=subprocess.STDOUT)
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                uri = urllib.parse.urlsplit(self.path)
                supplied = urllib.parse.parse_qs(uri.query).get('token', [''])[0]
                if not hmac.compare_digest(supplied, token):
                    self.send_error(403, 'Use the access link printed by the bridge'); return
                if uri.path == '/':
                    body = (ROOT/'bridge/viewer.html').read_bytes()
                    mime = 'text/html; charset=utf-8'
                elif uri.path == '/frame':
                    try:
                        # The producer replaces complete frames atomically. Use the
                        # opened file's own timestamp so freshness matches its bytes.
                        with frame.open('rb') as source:
                            import os
                            stamp = os.fstat(source.fileno()).st_mtime
                            body = source.read()
                        if capture.poll() is not None or time.time() - stamp > 2 or len(body) != 196608:
                            raise OSError('No fresh complete frame')
                    except OSError:
                        self.send_error(503, 'Waiting for a fresh P2 Pro frame'); return
                    mime = 'application/octet-stream'
                else:
                    self.send_error(404); return
                self.send_response(200)
                self.send_header('Content-Type', mime)
                self.send_header('Content-Length', str(len(body)))
                self.send_header('Cache-Control', 'no-store')
                self.send_header('Referrer-Policy', 'no-referrer')
                self.send_header('X-Content-Type-Options', 'nosniff')
                if uri.path == '/frame': self.send_header('X-Frame-Time', str(stamp))
                self.end_headers()
                try: self.wfile.write(body)
                except (BrokenPipeError, ConnectionResetError): pass
            def log_message(self, format, *args):
                pass  # Don't log access tokens.
        server = http.server.ThreadingHTTPServer(('0.0.0.0' if options.lan else '127.0.0.1', options.port), Handler)
        print(f'Local viewer: http://127.0.0.1:{options.port}/?token={token}', flush=True)
        if options.lan:
            print(f'On iPhone Safari use http://<this-Mac-LAN-IP>:{options.port}/?token={token}', flush=True)
            print('Thermal data stays on this network. Use only on a trusted LAN; HTTP is not encrypted.', flush=True)
        print('Camera remains connected to the Mac. Ctrl-C stops capture and the bridge.', flush=True)
        try:
            server.serve_forever(poll_interval=0.25)
        except KeyboardInterrupt:
            pass
        finally:
            server.server_close()
            capture.terminate()
            try: capture.wait(timeout=3)
            except subprocess.TimeoutExpired: capture.kill(); capture.wait()
            log.seek(0)
            print(log.read(), end='')
            log.close()

if __name__ == '__main__': main()
