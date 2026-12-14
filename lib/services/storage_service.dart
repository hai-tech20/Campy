import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Thin wrapper over the `campy-images` storage bucket.
///
/// The bucket's RLS policies require the first path segment to be the signed-in
/// user's id (see `schema.sql`), so every [buildPath] starts with the uid.
class StorageService {
  StorageService({required this.client});

  final SupabaseClient client;

  static const String bucket = 'campy-images';

  /// Builds a user-owned storage path: `<uid>/<folder>/<name>`.
  String buildPath({
    required String userId,
    required String folder,
    required String name,
  }) => '$userId/$folder/$name';

  /// Uploads [bytes] and returns the stored path (not the public URL).
  Future<String> upload({
    required String path,
    required Uint8List bytes,
    required String contentType,
  }) async {
    await client.storage.from(bucket).uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: true),
        );
    return path;
  }

  /// Public URL for a stored path (the bucket is public).
  String publicUrl(String path) =>
      client.storage.from(bucket).getPublicUrl(path);
}
