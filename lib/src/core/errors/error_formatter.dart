import 'package:supabase_flutter/supabase_flutter.dart';

/// Formats Supabase Auth, PostgREST, Storage, and network errors into safe,
/// actionable user messages without leaking internal stack traces.
class ErrorFormatter {
  const ErrorFormatter._();

  static String format(Object error) {
    if (error is AuthException) {
      final msg = error.message.trim();
      final lower = msg.toLowerCase();
      if (lower.contains('invalid login credentials')) {
        return 'Incorrect email or password. Please verify your credentials.';
      }
      if (lower.contains('email not confirmed')) {
        return 'Please verify your email address from the confirmation link before signing in.';
      }
      if (lower.contains('anonymous_provider_disabled') ||
          lower.contains('anonymous sign-ins are disabled')) {
        return 'Guest emergency sessions are disabled on this server. Sign in with Email or Google, or dial 999 directly.';
      }
      if (lower.contains('user already registered')) {
        return 'An account with this email already exists. Please sign in.';
      }
      if (lower.contains('password')) {
        return msg;
      }
      return msg.isNotEmpty ? msg : 'Authentication failed. Please try again.';
    }

    if (error is PostgrestException) {
      final msg = error.message.trim();
      if (msg.contains('QUOTE_APPROVAL_REQUIRED')) {
        return 'Customer quotation approval is required before starting repairs.';
      }
      if (error.code == '42501' || msg.toLowerCase().contains('row-level security')) {
        return 'You do not have permission to perform this action.';
      }
      return msg.isNotEmpty ? msg : 'Database request failed. Please try again.';
    }

    if (error is StorageException) {
      return error.message.trim().isNotEmpty
          ? error.message.trim()
          : 'File storage upload failed.';
    }

    final raw = error
        .toString()
        .replaceFirst(
          RegExp(r'^(Exception|StateError|Bad state|FormatException):\s*'),
          '',
        )
        .trim();
    if (raw.contains('SocketException') ||
        raw.toLowerCase().contains('failed host lookup')) {
      return 'Network connection error. Please check your internet connection.';
    }
    return raw.isNotEmpty ? raw : 'An unexpected error occurred.';
  }
}
