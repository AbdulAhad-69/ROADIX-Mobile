import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/auth_account_context.dart';
import 'supabase_service.dart';

/// Provides the active Supabase client instance.
final supabaseClientProvider = Provider<SupabaseClient>((ref) {
  return Supabase.instance.client;
});

/// Provides the Supabase auth client.
final supabaseAuthProvider = Provider<GoTrueClient>((ref) {
  return ref.watch(supabaseClientProvider).auth;
});

/// Stream of authentication state changes.
final authStateChangesProvider = StreamProvider<AuthState>((ref) {
  return ref.watch(supabaseAuthProvider).onAuthStateChange;
});

/// Current authenticated user (reactive).
final currentUserProvider = Provider<User?>((ref) {
  ref.watch(authStateChangesProvider);
  return ref.watch(supabaseAuthProvider).currentUser;
});

/// Current session (reactive).
final currentSessionProvider = Provider<Session?>((ref) {
  ref.watch(authStateChangesProvider);
  return ref.watch(supabaseAuthProvider).currentSession;
});

/// True only when a genuine authenticated Supabase session exists.
final isAuthenticatedProvider = Provider<bool>((ref) {
  return ref.watch(currentUserProvider) != null;
});

/// Server-verified role provider (`profiles.role`). Never trusts `user_metadata`.
final userRoleProvider = FutureProvider<String?>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return null;
  return SupabaseService().getUserRole();
});

/// Server-validated account state provider (`role`, `isActive`, `isAnonymous`,
/// mechanic profile & verification state). UI hint only; backend RLS/RPCs remain
/// authoritative.
final authAccountContextProvider =
    FutureProvider<AuthAccountContext?>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return null;
  return SupabaseService().getAccountContext();
});
