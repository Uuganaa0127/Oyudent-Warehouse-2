"""Offline checks for the warehouse HTTP relay. No listener or external API is used."""

import http.client
import io
import json
import os
import socket
import ssl
import unittest
import urllib.error
import urllib.request
from types import SimpleNamespace
from unittest.mock import Mock, patch

import warehouse_server as server


HOST = "127.0.0.1:8798"
ORIGIN = "http://" + HOST
AUTH = "Bearer offline-fixture"
ADMIN = "https://api.oyudent.com/admin/api/v1"


class RelayTest(unittest.TestCase):
    def setUp(self):
        # Exercise the real URL, header and error handling, substituting only
        # the network opener. No tests touch production storage or credentials.
        self.open = Mock(side_effect=AssertionError("Unexpected upstream request"))
        self.build = Mock(return_value=SimpleNamespace(open=self.open))
        for mock in (
            patch.object(urllib.request, "build_opener", self.build),
            patch.object(socket, "create_connection", side_effect=AssertionError("Offline only")),
            patch.dict(os.environ, {"WAREHOUSE_ORIGIN": ""}),
        ):
            mock.start()
            self.addCleanup(mock.stop)

    @staticmethod
    def reply(data):
        raw = io.BytesIO(json.dumps({"status": "success", "data": data}).encode())
        raw.status = 200
        return raw

    @staticmethod
    def call(route, method="GET", data=None, auth=None, origin=ORIGIN, **extra):
        """Run the HTTP handler over in-memory request and response streams."""
        headers = {"Host": HOST}
        if auth is not None:
            headers["Authorization"] = auth
        if origin is not None:
            headers["Origin"] = origin
        if data is not None:
            if not isinstance(data, bytes):
                data = json.dumps(data, ensure_ascii=False).encode()
            headers["Content-Length"] = str(len(data))
            headers["Content-Type"] = "application/json"
        headers.update(extra)
        request = [f"{method} /warehouse-api/{route} HTTP/1.1"]
        request.extend(f"{key}: {value}" for key, value in headers.items())
        packet = ("\r\n".join(request) + "\r\n\r\n").encode() + (data or b"")
        output = io.BytesIO()
        connection = SimpleNamespace(makefile=lambda *args: io.BytesIO(packet),
                                     sendall=output.write)
        server.Warehouse(connection, ("127.0.0.1", 12345), SimpleNamespace(server_port=8798))
        output.seek(0)
        response = http.client.HTTPResponse(SimpleNamespace(makefile=lambda *args: output))
        response.begin()
        return response.status, response.headers, response.read()

    def request(self, method, url, auth=None):
        self.build.assert_called_once_with(server.NoRedirect)
        self.open.assert_called_once()
        request = self.open.call_args.args[0]
        self.assertEqual((request.method, request.full_url), (method, url))
        self.assertEqual(request.get_header("Authorization"), auth)
        self.assertIsNone(request.get_header("Cookie"))
        return request

    def test_login_forwards_json_once_without_old_session_or_cookies(self):
        payload = {"username": "Тест", "password": "fixture-only"}
        self.open.side_effect = [self.reply({"accessToken": "offline"})]
        status, headers, body = self.call(
            "admin-user/login", "POST", payload, AUTH, Cookie="session=fixture",
        )
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["data"]["accessToken"], "offline")
        self.assertEqual(headers["Cache-Control"], "no-store")
        request = self.request("POST", ADMIN + "/admin-user/login")
        self.assertEqual(request.get_header("Content-type"), "application/json")
        self.assertEqual(json.loads(request.data), payload)

    def test_anonymous_check_reaches_real_route_and_preserves_401(self):
        self.open.side_effect = urllib.error.HTTPError(
            ADMIN + "/admin-user/info", 401, "Unauthorized", {}, io.BytesIO(b'{"error":"auth"}'),
        )
        self.addCleanup(self.open.side_effect.close)
        status, headers, body = self.call("admin-user/info", auth="", origin=None)
        self.assertEqual(status, 401)
        self.assertEqual(json.loads(body), {"error": "auth"})
        self.assertNotIn("X-Oyudent-Error", headers)
        self.assertIsNone(self.request("GET", ADMIN + "/admin-user/info").data)

    def test_expired_session_is_reported_to_the_client(self):
        self.open.side_effect = urllib.error.HTTPError(
            ADMIN + "/branch/ref", 401, "Unauthorized", {}, io.BytesIO(b'{"status":"error"}'),
        )
        self.addCleanup(self.open.side_effect.close)
        status, _, _ = self.call("branch/ref", auth=AUTH)
        self.assertEqual(status, 401)
        self.request("GET", ADMIN + "/branch/ref", AUTH)

    def test_branch_refs_use_verified_session_and_keep_query(self):
        refs = [{"id": 10, "name": "Oyudent"}, {"id": 22, "name": "Centech"}]
        self.open.side_effect = [self.reply(refs)]
        route = "branch/ref?search=Oyudent%20branch"
        status, _, body = self.call(route, auth=AUTH, origin=None)
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["data"], refs)
        self.request("GET", ADMIN + "/" + route, AUTH)

    def test_company_check_forwards_only_registration_number_and_no_authorization(self):
        self.open.side_effect = [self.reply({"name": "Fixture"})]
        payload = {"regNo": "1234567", "unrelated": "private"}
        status, _, _ = self.call("company/check-info", "POST", payload, AUTH)
        self.assertEqual(status, 200)
        request = self.request("POST", "https://admin.oyudent.com/api/company/check-info")
        self.assertEqual(json.loads(request.data), {"regNo": "1234567"})

    def test_upload_preserves_multipart_header_boundary_and_binary_contents(self):
        payload = (b'--boundary\r\nContent-Disposition: form-data; name="file"; '
                   b'filename="test.xlsx"\r\n\r\n\x00\xff\x80\r\n--boundary--\r\n')
        content_type = "multipart/form-data; boundary=boundary"
        self.open.side_effect = [self.reply({"dry_run": True})]
        route = "product/excel?branch_id=22"
        status, _, _ = self.call(route, "POST", payload, AUTH, **{"Content-Type": content_type})
        self.assertEqual(status, 200)
        request = self.request("POST", ADMIN + "/" + route, AUTH)
        self.assertEqual(request.get_header("Content-type"), content_type)
        self.assertEqual(request.data, payload)

    def test_no_session_or_wrong_origin_cannot_forward(self):
        for route, options in [
            ("branch/ref", {}),
            ("order/list", {"auth": "Basic fixture"}),
            ("counts?branch_id=10", {}),
            ("box-requests", {}),
            ("admin-user/login", {"method": "POST", "data": {}, "origin": "https://example.org"}),
            ("branch/ref", {"auth": AUTH, "Sec-Fetch-Site": "cross-site"}),
            ("branch/ref", {"auth": AUTH, "Host": "example.org"}),
            ("company/check-info", {"method": "POST", "origin": None, "data": {"regNo": "123"}}),
        ]:
            with self.subTest(route=route):
                self.assertEqual(self.call(route, **options)[0], 403)
        self.open.assert_not_called()

    def test_local_reports_require_a_branch_from_the_verified_profile(self):
        self.open.side_effect = [self.reply({"id": 4}), self.reply({"items": [{"id": 10}]})]
        with patch.object(server, "reports") as reports:
            status, _, _ = self.call("counts?branch_id=22", auth=AUTH)
            self.assertEqual(status, 403)
            reports.assert_not_called()
        requests = [call.args[0] for call in self.open.call_args_list]
        self.assertEqual([r.full_url for r in requests],
                         [ADMIN + "/admin-user/info", ADMIN + "/branch/ref"])
        self.assertEqual([r.get_header("Authorization") for r in requests], [AUTH, AUTH])

    def test_login_redirects_are_rejected_without_retry(self):
        self.open.side_effect = urllib.error.HTTPError(
            ADMIN + "/admin-user/login", 307, "Redirect",
            {"Location": "https://example.org"}, io.BytesIO(b"private"),
        )
        self.addCleanup(self.open.side_effect.close)
        status, headers, body = self.call("admin-user/login", "POST", {})
        self.assertEqual(status, 502)
        self.assertNotIn("Location", headers)
        self.assertNotIn(b"private", body)
        self.request("POST", ADMIN + "/admin-user/login")
        self.assertIsNone(server.NoRedirect().redirect_request(None))

    def test_transport_errors_supply_safe_localizable_diagnostics(self):
        for error, code, diagnostic in [
            (socket.gaierror("private"), 502, "dns"),
            (ssl.SSLError("private"), 502, "tls"),
            (PermissionError("private"), 502, "blocked"),
            (ConnectionRefusedError("private"), 502, "refused"),
            (TimeoutError("private"), 504, "timeout"),
            (OSError("private"), 502, None),
        ]:
            with self.subTest(diagnostic=diagnostic):
                self.open.side_effect = urllib.error.URLError(error)
                status, headers, body = self.call("admin-user/info")
                self.assertEqual(status, code)
                self.assertEqual(headers.get("X-Oyudent-Error"), diagnostic)
                self.assertNotIn(b"private", body)
                self.assertNotIn(AUTH.encode(), body)


if __name__ == "__main__":
    unittest.main()
