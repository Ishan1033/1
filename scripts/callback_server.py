import sys
import threading
import webbrowser
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse

class CallbackServer(HTTPServer):
    allow_reuse_address = True
    callback_url = None

class CallbackHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        parsed = urlparse(self.path)

        if parsed.path != "/callback":
            self.send_error(404, "Expected /callback")
            return

        self.server.callback_url = ("http://127.0.0.1:8888" + self.path)

        page = b"""
        <h1>Spotify login complete</h1>
        """

        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(page)))
        self.end_headers()
        self.wfile.write(page)

        threading.Thread(
            target=self.server.shutdown,
            daemon=True
        ).start()

    def log_message(self, format, *args):
        pass

if len(sys.argv) != 2:
    sys.exit("Usage: callback_server.py <authorization-url>")

authorization_url = sys.argv[1]
server = CallbackServer(("127.0.0.1", 8888), CallbackHandler)

webbrowser.open(authorization_url, new=1)
server.serve_forever()
server.server_close()

if server.callback_url:
    print(server.callback_url)
