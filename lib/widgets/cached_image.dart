import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Remote image loader backed by a persistent disk + memory cache.
///
/// Used wherever a photo comes from Supabase storage (feed, listing detail,
/// saved listings, avatars). Each image is downloaded once and then served from
/// cache on later scrolls and app launches, so browsing a full store does not
/// re-download every photo and burn bandwidth.
class CampyImage extends StatelessWidget {
  const CampyImage(
    this.url, {
    super.key,
    this.fit,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.placeholder,
    this.errorWidget,
  });

  final String url;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final Alignment alignment;
  final Widget? placeholder;
  final Widget? errorWidget;

  @override
  Widget build(BuildContext context) {
    final fallback =
        errorWidget ??
        Container(
          width: width,
          height: height,
          color: Colors.black12,
          alignment: Alignment.center,
          child: const Icon(
            Icons.broken_image_outlined,
            color: Colors.black45,
          ),
        );
    return CachedNetworkImage(
      imageUrl: url,
      fit: fit,
      width: width,
      height: height,
      alignment: alignment,
      fadeInDuration: const Duration(milliseconds: 120),
      memCacheWidth: _memCacheWidth(context),
      placeholder: (context, _) =>
          placeholder ??
          Container(
            width: width,
            height: height,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
      errorWidget: (context, _, _) => fallback,
    );
  }

  int? _memCacheWidth(BuildContext context) {
    final target = width;
    if (target == null || !target.isFinite || target <= 0) return null;
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return (target * ratio).round();
  }
}

/// Disk/memory-backed [ImageProvider] for avatars and other [DecorationImage]s,
/// so profile photos are cached just like the full-size listing photos.
ImageProvider campyImageProvider(String url) => CachedNetworkImageProvider(url);
