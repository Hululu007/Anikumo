import 'package:dio/dio.dart';
import 'package:anikumo/request/core/acceleration_interceptors.dart';
import 'package:anikumo/request/core/dio_logger_interceptor.dart';
import 'package:anikumo/request/core/ech_adapter.dart';
import 'package:anikumo/request/core/network_config.dart';
import 'package:anikumo/request/core/traffic_interceptor.dart';
import 'package:anikumo/services/network/traffic_stats.dart';
import 'package:anikumo/utils/http_headers.dart';

class DioFactory {
  DioFactory._();

  static Dio? _apiDio;
  static Dio? _bangumiDio;
  static Dio? _pluginDio;
  static Dio? _downloadDio;

  static Dio get apiDio => _apiDio ??= _create(
    NetworkConfig.fromSettings(),
    defaultHeaders: {'referer': '', 'user-agent': getRandomUA()},
  );

  static Dio get bangumiDio => _bangumiDio ??= _create(
    NetworkConfig.fromSettings(),
    defaultHeaders: {'referer': ''},
    interceptors: [BangumiAccelerationInterceptor()],
    ech: true,
  );

  static Dio get pluginDio => _pluginDio ??= _create(
    NetworkConfig.fromSettings(),
    defaultHeaders: {
      'user-agent': getRandomUA(),
      'accept-language': getRandomAcceptedLanguage(),
    },
  );

  static Dio get downloadDio => _downloadDio ??= _create(
    NetworkConfig.fromSettings(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
    ),
    defaultHeaders: {'user-agent': getRandomUA()},
    trafficKind: TrafficKind.download,
  );

  static Dio createForConfig(NetworkConfig config) {
    return _create(config);
  }

  static void reset() {
    // Retire old adapters without interrupting requests already in flight.
    _apiDio?.close();
    _bangumiDio?.close();
    _pluginDio?.close();
    _downloadDio?.close();
    _apiDio = null;
    _bangumiDio = null;
    _pluginDio = null;
    _downloadDio = null;
  }

  static Dio _create(
    NetworkConfig config, {
    Map<String, dynamic> defaultHeaders = const {},
    List<Interceptor> interceptors = const [],
    bool ech = false,
    // Batch 304 (#12): every factory Dio feeds the
    // per-day traffic buckets; downloads count apart.
    TrafficKind trafficKind = TrafficKind.api,
  }) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: config.connectTimeout,
        receiveTimeout: config.receiveTimeout,
        sendTimeout: config.sendTimeout,
        headers: defaultHeaders,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
    dio.httpClientAdapter = ech
        ? EchAdapter(fallback: config.createAdapter(), config: config)
        : config.createAdapter();
    dio.interceptors.addAll(interceptors);
    dio.interceptors.add(TrafficInterceptor(trafficKind));
    if (config.enableLog) {
      dio.interceptors.add(DioLoggerInterceptor());
    }
    return dio;
  }
}
