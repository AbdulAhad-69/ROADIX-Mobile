/// Compile-time application configuration injected via
/// `--dart-define` or `--dart-define-from-file=.env`.
class AppConfig {
  const AppConfig._();

  static const String _expoSupabaseUrl =
      String.fromEnvironment('EXPO_PUBLIC_SUPABASE_URL');
  static const String _roadixSupabaseUrl =
      String.fromEnvironment('ROADIX_SUPABASE_URL');
  static const String _stdSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _defaultSupabaseUrl =
      'https://rgzmoqpkugpcqfryrjkj.supabase.co';

  static const String _expoSupabaseAnonKey =
      String.fromEnvironment('EXPO_PUBLIC_SUPABASE_ANON_KEY');
  static const String _roadixSupabaseAnonKey =
      String.fromEnvironment('ROADIX_SUPABASE_ANON_KEY');
  static const String _stdSupabaseAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY');
  static const String _defaultSupabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJnem1vcXBrdWdwY3FmcnlyamtqIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE5MDg0MjAsImV4cCI6MjEwNzQ4NDQyMH0.7uNmiq7vQPnnSqqOFmlcSFuouSq68gt_xRny2xKYmxI';

  static const String _expoGeoapifyKey =
      String.fromEnvironment('EXPO_PUBLIC_GEOAPIFY_API_KEY');
  static const String _stdGeoapifyKey =
      String.fromEnvironment('GEOAPIFY_API_KEY');
  static const String _mapStyleOverride =
      String.fromEnvironment('MAP_STYLE_URL');

  static const String _cloudinaryCloudEnv =
      String.fromEnvironment('CLOUDINARY_CLOUD_NAME');
  static const String _cloudinaryApiKeyEnv =
      String.fromEnvironment('CLOUDINARY_API_KEY');
  static const String _cloudinaryUploadPresetEnv =
      String.fromEnvironment('CLOUDINARY_UPLOAD_PRESET');
  static const String _googleMapsApiKeyEnv =
      String.fromEnvironment('GOOGLE_MAPS_API_KEY');
  static const String _mapsApiKeyEnv = String.fromEnvironment('MAPS_API_KEY');
  static const String _expoGoogleMapsApiKeyEnv =
      String.fromEnvironment('EXPO_PUBLIC_GOOGLE_MAPS_API_KEY');
  static const String _googleWebClientIdEnv =
      String.fromEnvironment('EXPO_PUBLIC_GOOGLE_WEB_CLIENT_ID');
  static const String _googleAndroidClientIdEnv =
      String.fromEnvironment('EXPO_PUBLIC_GOOGLE_ANDROID_CLIENT_ID');

  static String _firstNonEmpty(List<String> candidates) {
    for (final value in candidates) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }

  /// Retained for async startup initialization hooks.
  static Future<void> initialize() async {}

  static String get supabaseUrl => _firstNonEmpty([
        _expoSupabaseUrl,
        _roadixSupabaseUrl,
        _stdSupabaseUrl,
        _defaultSupabaseUrl,
      ]);

  static String get supabaseAnonKey => _firstNonEmpty([
        _expoSupabaseAnonKey,
        _roadixSupabaseAnonKey,
        _stdSupabaseAnonKey,
        _defaultSupabaseAnonKey,
      ]);

  static String get geoapifyApiKey => _firstNonEmpty([
        _expoGeoapifyKey,
        _stdGeoapifyKey,
      ]);

  static String get mapStyleUrl {
    if (_mapStyleOverride.trim().isNotEmpty) {
      return _mapStyleOverride.trim();
    }
    final key = geoapifyApiKey;
    if (key.isNotEmpty) {
      return 'https://maps.geoapify.com/v1/styles/osm-bright-smooth/style.json?apiKey=$key';
    }
    return 'https://tiles.openfreemap.org/styles/liberty';
  }

  static const String appTitle = 'ROADIX';
  static const String oauthRedirectUrl = 'io.supabase.roadix://login-callback';
  static const String paymentCallbackUrl = 'io.supabase.roadix://payment-callback';

  static const double initialSearchRadiusKm = 5.0;
  static const double expansionRadiusKm = 2.5;
  static const int dispatchTimeoutSeconds = 45;
  static const String emergencyHotline = '999';

  static const bool sslcommerzIsSandbox = bool.fromEnvironment(
    'SSLCOMMERZ_IS_SANDBOX',
    defaultValue: true,
  );

  static String get sslcommerzSessionUrl => sslcommerzIsSandbox
      ? 'https://sandbox.sslcommerz.com/gwprocess/v4/api.php'
      : 'https://securepay.sslcommerz.com/gwprocess/v4/api.php';

  static const bool aamarPayIsSandbox = bool.fromEnvironment(
    'AAMARPAY_IS_SANDBOX',
    defaultValue: true,
  );

  static String get aamarPayBaseUrl => aamarPayIsSandbox
      ? 'https://sandbox.aamarpay.com'
      : 'https://secure.aamarpay.com';

  static String get aamarPayPaymentUrl => '$aamarPayBaseUrl/jsonpost.php';

  static String get cloudinaryCloudName => _firstNonEmpty([
        _cloudinaryCloudEnv,
        'kefzjqi3',
      ]);

  static String get cloudinaryApiKey => _cloudinaryApiKeyEnv.trim();
  static String get cloudinaryUploadPreset => _cloudinaryUploadPresetEnv.trim();

  static String get googleMapsApiKey => _firstNonEmpty([
        _googleMapsApiKeyEnv,
        _mapsApiKeyEnv,
        _expoGoogleMapsApiKeyEnv,
      ]);

  static bool get hasGoogleMapsApiKey => googleMapsApiKey.isNotEmpty;

  static String get googleWebClientId => _googleWebClientIdEnv.trim();
  static String get googleAndroidClientId => _googleAndroidClientIdEnv.trim();
  static bool get isGoogleAuthConfigured => isConfigured;

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  static const bool isProduction = bool.fromEnvironment('dart.vm.product');
}
