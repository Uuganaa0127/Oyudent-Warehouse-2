import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException, TlsException;

import 'package:http/http.dart' as http;

import 'invoices.dart';

/// An authenticated account for this run only. Never add the session to a
/// workspace snapshot, an invoice, or a draft.
class LoginSession {
  const LoginSession({
    required this.token,
    required this.displayName,
    required this.accountId,
    this.access = const {},
  });

  final String token;
  final String displayName;
  final String accountId;
  final Map<String, dynamic> access;
}

/// Do not display server response bodies or transport exceptions. Either could
/// contain credentials or details of the account.
enum LoginFailure implements Exception {
  missing(
    'Enter your username and password.',
    'Нэвтрэх нэр, нууц үгээ оруулна уу.',
  ),
  credentials(
    'Check your username and password and try again.',
    'Нэвтрэх нэр, нууц үгээ шалгаад дахин оролдоно уу.',
  ),
  denied(
    'This account could not access Oyudent. Check your account permissions.',
    'Энэ бүртгэлээр нэвтрэх боломжгүй байна. Хандах эрхээ шалгана уу.',
  ),
  limited(
    'Too many attempts. Please wait before trying again.',
    'Олон удаа оролдлоо. Түр хүлээгээд дахин оролдоно уу.',
  ),
  timeout(
    'Oyudent did not respond in time. Check the connection and try again.',
    'Оюудентийн сервер хугацаандаа хариу өгсөнгүй. Холболтоо шалгаад дахин оролдоно уу.',
  ),
  dns(
    'DNS could not find api.oyudent.com. Check the network’s DNS service.',
    'DNS үйлчилгээ api.oyudent.com хаягийг олсонгүй. Сүлжээний DNS тохиргоог шалгана уу.',
  ),
  tls(
    'A secure connection to api.oyudent.com failed. Check the device date and the server certificate.',
    'api.oyudent.com руу аюулгүй холболт үүссэнгүй. Төхөөрөмжийн огноо болон серверийн гэрчилгээг шалгана уу.',
  ),
  blocked(
    'Network access to api.oyudent.com was blocked. Check with your network administrator.',
    'Сүлжээний хандалт хаалттай байна. Сүлжээний хариуцагчаас api.oyudent.com хаягийн хандалтыг шалгуулна уу.',
  ),
  refused(
    'The connection to api.oyudent.com was refused. Check that the service is available.',
    'api.oyudent.com холболтоос татгалзлаа. Сервер ажиллаж байгаа эсэхийг шалгана уу.',
  ),
  proxy(
    'Your network proxy requires authentication. Contact your network administrator.',
    'Сүлжээний прокси нэвтрэх эрх шаардаж байна. Сүлжээний хариуцагчтай холбогдоно уу.',
  ),
  browser(
    'The browser could not contact Oyudent. Check network access and whether the API allows this site. You can also use the Windows app.',
    'Хөтөч Оюудентийн системтэй холбогдож чадсангүй. Сүлжээ болон энэ сайтын API хандалтыг шалгана уу. Windows програмыг мөн ашиглаж болно.',
  ),
  relay(
    'The warehouse web service did not respond. Check that the local server is running.',
    'Агуулахын вэб үйлчилгээ хариу өгсөнгүй. Дотоод сервер ажиллаж байгаа эсэхийг шалгана уу.',
  ),
  gateway(
    'The warehouse service could not reach api.oyudent.com. Check the server’s internet connection.',
    'Агуулахын сервер api.oyudent.com хаягтай холбогдож чадсангүй. Серверийн интернет холболтыг шалгана уу.',
  ),
  route(
    'The Oyudent sign-in service was not found. Check the API address and app version.',
    'Оюудентийн нэвтрэх үйлчилгээ олдсонгүй. API хаяг болон програмын хувилбарыг шалгана уу.',
  ),
  connection(
    'The connection to api.oyudent.com was interrupted. Use Check connection before trying again.',
    'api.oyudent.com холболт тасарлаа. Дахин оролдохоос өмнө “Холболт шалгах” дээр дарна уу.',
  ),
  unavailable(
    'Oyudent sign-in is unavailable. Try again later.',
    'Оюудентийн нэвтрэх үйлчилгээ түр ажиллахгүй байна. Дараа дахин оролдоно уу.',
  ),
  invalid(
    'Oyudent returned an incomplete sign-in response. Please sign in again.',
    'Нэвтрэх мэдээлэл дутуу ирлээ. Дахин нэвтэрнэ үү.',
  ),
  unexpected(
    'Sign-in could not finish. Try again or continue locally.',
    'Нэвтрэх үйлдэл дууссангүй. Дахин оролдох эсвэл дотоод горимоор үргэлжлүүлнэ үү.',
  );

  const LoginFailure(this._en, this._mn);
  final String _en, _mn;
  String message(bool mn) => mn ? _mn : _en;
}

bool get _relay =>
    Uri.parse(InvoiceBook.defaultBaseUrl).path == '/warehouse-api';
Uri _admin(String method) =>
    Uri.parse('${InvoiceBook.defaultBaseUrl}/admin-user/$method');

LoginFailure _socketFailure(SocketException error) {
  final message = error.message.toLowerCase();
  final code = error.osError?.errorCode;
  if (const {11001, 11002, 11003, 11004}.contains(code) ||
      message.contains('failed host lookup') ||
      message.contains('no such host')) {
    return LoginFailure.dns;
  }
  return switch (code) {
    10013 || 13 || 1 => LoginFailure.blocked,
    10061 || 111 || 61 => LoginFailure.refused,
    10060 || 110 || 60 => LoginFailure.timeout,
    _ => LoginFailure.connection,
  };
}

/// Use the same transport and redirect policy for checks and both sign-in
/// steps. A failed credential POST is never sent to a second server.
Future<http.Response> _send(
  http.Client client,
  http.Request request,
  Duration timeout,
) async {
  request
    ..followRedirects = false
    ..headers['Accept'] = 'application/json';
  try {
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
    final status = response.statusCode;
    if (status == 407) throw LoginFailure.proxy;
    if (status == 429) throw LoginFailure.limited;
    if (status == 404 || status == 405) throw LoginFailure.route;
    if (_relay && (status == 502 || status == 504)) {
      throw switch (response.headers['x-oyudent-error']) {
        'dns' => LoginFailure.dns,
        'tls' => LoginFailure.tls,
        'blocked' => LoginFailure.blocked,
        'refused' => LoginFailure.refused,
        'timeout' => LoginFailure.timeout,
        _ => status == 504 ? LoginFailure.timeout : LoginFailure.gateway,
      };
    }
    if (status == 408 || status == 504) throw LoginFailure.timeout;
    return response;
  } on LoginFailure {
    rethrow;
  } on TimeoutException {
    throw LoginFailure.timeout;
  } on TlsException {
    throw LoginFailure.tls;
  } on SocketException catch (e) {
    // IOClient's wrapped socket exception also implements ClientException.
    throw _socketFailure(e);
  } on http.ClientException {
    if (_relay) throw LoginFailure.relay;
    if (const bool.fromEnvironment('dart.library.js_interop')) {
      throw LoginFailure.browser;
    }
    throw LoginFailure.connection;
  } on Exception {
    throw LoginFailure.connection;
  }
}

/// Explicit connectivity check from the original warehouse sign-in page.
/// Never use a typed username, password or a saved account for this request.
Future<void> checkOyudentConnection({
  http.Client? client,
  Duration timeout = const Duration(seconds: 12),
}) async {
  final transport = client ?? http.Client();
  try {
    final response = await _send(
      transport,
      http.Request('GET', _admin('info'))
        ..headers['Content-Type'] = 'application/json'
        ..headers['Authorization'] = '',
      timeout,
    );
    // A protected endpoint normally rejects this anonymous request.
    if (response.statusCode == 401) return;
    if (response.statusCode == 403) throw LoginFailure.blocked;
    if (response.statusCode != 200) throw LoginFailure.unavailable;
    final result = jsonDecode(utf8.decode(response.bodyBytes));
    if (result is! Map<String, dynamic> ||
        !result.keys.any(
          const {'data', 'status', 'message', 'success'}.contains,
        )) {
      throw LoginFailure.invalid;
    }
  } on FormatException {
    throw LoginFailure.invalid;
  } finally {
    if (client == null) transport.close();
  }
}

/// Match the original Warehouse and POS sign-in contract. The account
/// must be verified before a session can be used.
Future<LoginSession> loginOyudent(
  String username,
  String password, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final name = username.trim();
  if (name.isEmpty || password.isEmpty) throw LoginFailure.missing;

  final transport = client ?? http.Client();
  Future<Object?> request(http.Request request) async {
    final response = await _send(transport, request, timeout);
    final code = response.statusCode;
    if (code < 200 || code >= 300) {
      throw switch (code) {
        400 ||
        401 ||
        422 when request.method == 'POST' => LoginFailure.credentials,
        401 || 403 => LoginFailure.denied,
        _ => LoginFailure.unavailable,
      };
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    if (json is! Map<String, dynamic>) throw LoginFailure.invalid;
    if (json['success'] == false ||
        (json['status'] != null && json['status'] != 'success')) {
      throw request.method == 'POST'
          ? LoginFailure.credentials
          : LoginFailure.denied;
    }
    return json['data'];
  }

  try {
    final payload = await request(
      http.Request('POST', _admin('login'))
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = utf8.encode(
          jsonEncode({'username': name, 'password': password}),
        ),
    );
    final raw = payload is Map
        ? payload['accessToken'] ?? payload['access_token'] ?? payload['token']
        : payload;
    if (raw is! String || raw.contains(RegExp(r'[\r\n]'))) {
      throw LoginFailure.invalid;
    }
    final token = raw.trim().replaceFirst(
      RegExp(r'^Bearer +', caseSensitive: false),
      '',
    );
    if (!RegExp(r'^[!-~]+$').hasMatch(token)) throw LoginFailure.invalid;

    final profile = await request(
      http.Request('GET', _admin('info'))
        ..headers['Authorization'] = 'Bearer $token',
    );
    if (profile is! Map<String, dynamic> || profile.isEmpty) {
      throw LoginFailure.invalid;
    }
    final display = [
      profile['name'],
      profile['username'],
      profile['email'],
      name,
    ].whereType<String>().map((v) => v.trim()).firstWhere((v) => v.isNotEmpty);
    final id = profile['id']?.toString().trim() ?? '';
    return LoginSession(
      token: token,
      displayName: display,
      accountId: id.isEmpty ? name : id,
      access: Map.unmodifiable({
        for (final key in const ['roles', 'perms'])
          if (profile[key] case final List<dynamic> values)
            key: List<String>.unmodifiable(values.whereType<String>()),
        if (profile['roleCode'] case final String value) 'roleCode': value,
      }),
    );
  } on FormatException {
    throw LoginFailure.invalid;
  } finally {
    if (client == null) transport.close();
  }
}
