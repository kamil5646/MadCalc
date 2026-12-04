import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

/// Zlecenie z programu MAD-MAG Biuro (do wyboru przy wysyłaniu planu).
class BiuroJob {
  BiuroJob({
    required this.id,
    required this.number,
    required this.title,
    required this.client,
    required this.stage,
  });

  final int id;
  final String number;
  final String title;
  final String client;
  final String stage;

  factory BiuroJob.fromJson(Map<String, dynamic> j) => BiuroJob(
    id: (j['id'] as num).toInt(),
    number: (j['number'] ?? '').toString(),
    title: (j['title'] ?? '').toString(),
    client: (j['client_name'] ?? '').toString(),
    stage: (j['stage'] ?? '').toString(),
  );
}

class BiuroException implements Exception {
  BiuroException(this.message, {this.needsPairing = false});
  final String message;
  final bool needsPairing;
  @override
  String toString() => message;
}

/// Połączenie z MAD-MAG Biuro przez jego lokalny serwer (port 8790).
/// Na tym samym komputerze działa bez parowania; z innego urządzenia
/// trzeba raz wpisać adres Biura i kod z Biura (Ustawienia → Połącz telefon).
class BiuroService {
  static const String defaultUrl = 'http://127.0.0.1:8790';
  static const String _urlKey = 'biuro_url';
  static const String _tokenKey = 'biuro_token';

  Future<String> get url async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_urlKey) ?? defaultUrl;
  }

  Future<bool> get isPaired async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_tokenKey) ?? '').isNotEmpty;
  }

  /// Zapisuje adres Biura i paruje urządzenie kodem z Biura.
  Future<void> pair(String address, String code) async {
    final base = normalizeUrl(address);
    final client = _client();
    try {
      final req = await client.postUrl(Uri.parse('$base/api/pair'));
      req.headers.set('X-Biuro', '1');
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'code': code.trim(), 'name': 'MadCalc (${Platform.localHostname})'}));
      final res = await req.close();
      final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      if (body['ok'] != true) {
        throw BiuroException((body['error'] ?? 'Parowanie nie wyszło.').toString());
      }
      final token = res.cookies.where((c) => c.name == 'biuro_token').map((c) => c.value).firstOrNull;
      if (token == null || token.isEmpty) {
        throw BiuroException('Biuro nie zwróciło klucza połączenia.');
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_urlKey, base);
      await prefs.setString(_tokenKey, token);
    } on SocketException {
      throw BiuroException('Nie mogę połączyć się z Biurem pod adresem $base.');
    } finally {
      client.close();
    }
  }

  /// Ustawia adres bez parowania (np. powrót do tego komputera).
  Future<void> setUrl(String address) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_urlKey, normalizeUrl(address));
    await prefs.remove(_tokenKey);
  }

  Future<List<BiuroJob>> jobs({String query = ''}) async {
    final data = await _call('jobs', {'show': 'otwarte', 'q': query});
    return (data as List<dynamic>)
        .map((e) => BiuroJob.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> addMaterial(int jobId, String name, String qty) async {
    await _call('mat_add', {'job_id': jobId, 'name': name, 'qty': qty});
  }

  Future<void> uploadFile(int jobId, String name, Uint8List bytes) async {
    final base = await url;
    final client = _client();
    try {
      final uri = Uri.parse('$base/api/file').replace(queryParameters: {'job': '$jobId', 'name': name});
      final req = await client.postUrl(uri);
      await _headers(req);
      req.headers.contentType = ContentType.binary;
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close();
      await _result(res);
    } on SocketException {
      throw BiuroException(_offline(base));
    } finally {
      client.close();
    }
  }

  Future<dynamic> _call(String action, Map<String, dynamic> args) async {
    final base = await url;
    final client = _client();
    try {
      final req = await client.postUrl(Uri.parse('$base/api/$action'));
      await _headers(req);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(args));
      final res = await req.close();
      return await _result(res);
    } on SocketException {
      throw BiuroException(_offline(base));
    } finally {
      client.close();
    }
  }

  Future<void> _headers(HttpClientRequest req) async {
    req.headers.set('X-Biuro', '1');
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey) ?? '';
    if (token.isNotEmpty) req.cookies.add(Cookie('biuro_token', token));
  }

  Future<dynamic> _result(HttpClientResponse res) async {
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode == 401) {
      throw BiuroException('To urządzenie nie jest połączone z Biurem.', needsPairing: true);
    }
    Map<String, dynamic> body;
    try {
      body = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      throw BiuroException('Biuro odpowiedziało niezrozumiale (kod ${res.statusCode}).');
    }
    if (body['ok'] != true) throw BiuroException((body['error'] ?? 'Błąd Biura.').toString());
    return body['data'];
  }

  HttpClient _client() => HttpClient()..connectionTimeout = const Duration(seconds: 5);

  String _offline(String base) =>
      'Nie mogę połączyć się z MAD-MAG Biuro ($base). Sprawdź, czy program Biuro jest uruchomiony.';

  static String normalizeUrl(String address) {
    var a = address.trim();
    if (a.isEmpty) return defaultUrl;
    if (!a.startsWith('http://') && !a.startsWith('https://')) a = 'http://$a';
    final u = Uri.parse(a);
    final port = u.hasPort ? u.port : 8790;
    return '${u.scheme}://${u.host}:$port';
  }
}
