import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// One scripted HTTP reply for [scriptedDio].
typedef FakeReply = ({int status, Object? data});

FakeReply ok([Object? data]) => (status: 200, data: data);
FakeReply status(int code, [Object? data]) => (status: code, data: data);

/// A Dio answered in-process by [handler] (KAN-131): no network, real Dio
/// semantics. The reply comes from Dio's transport layer (an
/// [HttpClientAdapter]), so every interceptor the code under test adds, such
/// as AuthInterceptor attaching the token, runs exactly as on a device, on
/// requests and on responses. Non-2xx replies reject as bad responses;
/// throwing a [DioException] from [handler] simulates transport failures.
/// Every request, as finally sent, is appended to [log].
Dio scriptedDio(
  FutureOr<FakeReply> Function(RequestOptions request) handler, {
  List<RequestOptions>? log,
}) {
  return Dio(BaseOptions(baseUrl: 'http://test.local'))
    ..httpClientAdapter = _ScriptedAdapter(handler, log);
}

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._handler, this._log);

  final FutureOr<FakeReply> Function(RequestOptions request) _handler;
  final List<RequestOptions>? _log;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    _log?.add(options);
    final reply = await _handler(options);
    final data = reply.data;
    if (data is List<int>) {
      return ResponseBody.fromBytes(data, reply.status);
    }
    // Encoded as JSON so Dio decodes it back to the same value (a map, a
    // list, a bare string, null), as it would a real server's JSON body.
    return ResponseBody.fromString(
      jsonEncode(data),
      reply.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A transport-level failure (no HTTP response): offline, DNS, timeout.
DioException offline(RequestOptions request) =>
    DioException.connectionError(requestOptions: request, reason: 'offline');

/// A Dio whose every call throws a non-Dio error, to reach the defensive
/// `catch (error)` branches services keep for programming errors.
class BrokenDio extends Fake implements Dio {
  @override
  BaseOptions options = BaseOptions();

  @override
  final Interceptors interceptors = Interceptors();

  Never _boom() => throw StateError('broken client');

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async => _boom();

  @override
  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async => _boom();

  @override
  Future<Response<T>> patch<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async => _boom();

  @override
  Future<Response<T>> delete<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) async => _boom();
}
