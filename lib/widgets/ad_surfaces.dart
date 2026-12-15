import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/ads_service.dart';
import '../services/storage_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

const _prefsKey = 'campy_promo_popup_last';

/// A small, always-visible transparency label. Every ad shown to a member must
/// carry this.
class _SponsoredPill extends StatelessWidget {
  const _SponsoredPill({this.onDark = false});

  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: onDark ? Colors.black.withValues(alpha: 0.55) : _orange,
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Text(
        'Sponsored',
        style: TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// The ad creative: a network image when the campaign has one, otherwise a
/// branded gradient placeholder showing the shop name.
Widget _adImage(SupabaseClient client, ActiveAd ad) {
  final path = ad.imagePath;
  if (path != null && path.isNotEmpty) {
    return Image.network(
      StorageService(client: client).publicUrl(path),
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => _adPlaceholder(ad),
    );
  }
  return _adPlaceholder(ad);
}

Widget _adPlaceholder(ActiveAd ad) {
  return Container(
    alignment: Alignment.center,
    padding: const EdgeInsets.all(16),
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_navy, _teal],
      ),
    ),
    child: Text(
      ad.shopName,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w900,
        fontSize: 18,
      ),
    ),
  );
}

/// Horizontally paged, auto-advancing banner carousel for the home surface.
class HomeBannerCarousel extends StatefulWidget {
  const HomeBannerCarousel({
    super.key,
    required this.client,
    this.universityId,
    required this.onOpen,
  });

  final SupabaseClient client;
  final String? universityId;
  final void Function(ActiveAd ad) onOpen;

  @override
  State<HomeBannerCarousel> createState() => _HomeBannerCarouselState();
}

class _HomeBannerCarouselState extends State<HomeBannerCarousel> {
  final PageController _controller = PageController();
  Timer? _timer;
  List<ActiveAd> _ads = const [];
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ads = await AdsService(client: widget.client).activeAds(
      'banner',
      universityId: widget.universityId,
      limit: 5,
    );
    if (!mounted) return;
    setState(() => _ads = ads);
    if (ads.isNotEmpty) {
      _recordImpression(ads.first);
    }
    if (ads.length > 1) {
      _timer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _autoAdvance(),
      );
    }
  }

  void _autoAdvance() {
    if (!mounted || !_controller.hasClients || _ads.length < 2) return;
    final next = (_index + 1) % _ads.length;
    _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );
  }

  void _recordImpression(ActiveAd ad) {
    AdsService(client: widget.client).recordEvent(ad.campaignId, 'impression');
  }

  void _handleTap(ActiveAd ad) {
    AdsService(client: widget.client).recordEvent(ad.campaignId, 'click');
    widget.onOpen(ad);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ads.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 150,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: PageView.builder(
              controller: _controller,
              itemCount: _ads.length,
              onPageChanged: (index) {
                setState(() => _index = index);
                _recordImpression(_ads[index]);
              },
              itemBuilder: (context, index) {
                final ad = _ads[index];
                return GestureDetector(
                  onTap: () => _handleTap(ad),
                  child: _BannerPage(client: widget.client, ad: ad),
                );
              },
            ),
          ),
        ),
        if (_ads.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _ads.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _index ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _index
                          ? _orange
                          : _navy.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _BannerPage extends StatelessWidget {
  const _BannerPage({required this.client, required this.ad});

  final SupabaseClient client;
  final ActiveAd ad;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _adImage(client, ad),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            height: 96,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.72),
                ],
              ),
            ),
          ),
        ),
        const Positioned(left: 10, top: 10, child: _SponsoredPill(onDark: true)),
        Positioned(
          left: 14,
          right: 14,
          bottom: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                ad.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
              if (ad.body.isNotEmpty)
                Text(
                  ad.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The home promo tile: a rotating spotlight filled by vendor / student
/// "spotlight" campaigns (banners, special offers). When no campaign is live it
/// renders [fallback] (the welcome banner), so the tile is never empty.
class HomeSpotlight extends StatefulWidget {
  const HomeSpotlight({
    super.key,
    required this.client,
    this.universityId,
    required this.onOpen,
    required this.fallback,
  });

  final SupabaseClient client;
  final String? universityId;
  final void Function(ActiveAd ad) onOpen;
  final Widget fallback;

  @override
  State<HomeSpotlight> createState() => _HomeSpotlightState();
}

class _HomeSpotlightState extends State<HomeSpotlight> {
  final PageController _controller = PageController();
  Timer? _timer;
  List<ActiveAd> _ads = const [];
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ads = await AdsService(client: widget.client).activeAds(
      'spotlight',
      universityId: widget.universityId,
      limit: 5,
    );
    if (!mounted) return;
    setState(() => _ads = ads);
    if (ads.isNotEmpty) {
      AdsService(
        client: widget.client,
      ).recordEvent(ads.first.campaignId, 'impression');
    }
    if (ads.length > 1) {
      _timer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _autoAdvance(),
      );
    }
  }

  void _autoAdvance() {
    if (!mounted || !_controller.hasClients || _ads.length < 2) return;
    final next = (_index + 1) % _ads.length;
    _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );
  }

  void _handleTap(ActiveAd ad) {
    AdsService(client: widget.client).recordEvent(ad.campaignId, 'click');
    widget.onOpen(ad);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ads.isEmpty) return widget.fallback;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 150,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: PageView.builder(
              controller: _controller,
              itemCount: _ads.length,
              onPageChanged: (index) {
                setState(() => _index = index);
                AdsService(
                  client: widget.client,
                ).recordEvent(_ads[index].campaignId, 'impression');
              },
              itemBuilder: (context, index) {
                final ad = _ads[index];
                return GestureDetector(
                  onTap: () => _handleTap(ad),
                  child: _BannerPage(client: widget.client, ad: ad),
                );
              },
            ),
          ),
        ),
        if (_ads.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _ads.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _index ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _index
                          ? _orange
                          : _navy.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A horizontal rail of sponsored vendor cards, supplied by the caller.
class FeaturedVendorRail extends StatelessWidget {
  const FeaturedVendorRail({
    super.key,
    required this.ads,
    required this.onOpen,
  });

  final List<ActiveAd> ads;
  final void Function(ActiveAd ad) onOpen;

  Future<void> _open(BuildContext context, ActiveAd ad) async {
    await AdsService(client: Supabase.instance.client)
        .recordEvent(ad.campaignId, 'click');
    if (!context.mounted) return;
    onOpen(ad);
  }

  @override
  Widget build(BuildContext context) {
    if (ads.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Row(
          children: [
            Icon(Icons.storefront_outlined, size: 18, color: _navy),
            SizedBox(width: 8),
            Text(
              'Shops on campus',
              style: TextStyle(
                color: _navy,
                fontWeight: FontWeight.w900,
                fontSize: 16,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ads.length,
            separatorBuilder: (context, index) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final ad = ads[index];
              return _VendorCard(
                ad: ad,
                onTap: () => _open(context, ad),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _VendorCard extends StatelessWidget {
  const _VendorCard({required this.ad, required this.onTap});

  final ActiveAd ad;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 240,
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: _navy.withValues(alpha: 0.08)),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        ad.shopName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _navy,
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (ad.shopVerified)
                      const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(Icons.verified, size: 15, color: _teal),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  ad.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _navy,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                if (ad.body.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    ad.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _navy.withValues(alpha: 0.6),
                      fontSize: 12,
                    ),
                  ),
                ],
                const Spacer(),
                const _SponsoredPill(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows the daily promo popup at most once per calendar day.
Future<void> maybeShowPromoPopup(
  BuildContext context, {
  required SupabaseClient client,
  String? universityId,
  required void Function(ActiveAd ad) onOpen,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = _todayKey();
    if (prefs.getString(_prefsKey) == today) return;

    final ads = await AdsService(client: client).activeAds(
      'popup',
      universityId: universityId,
      limit: 1,
    );
    if (ads.isEmpty || !context.mounted) return;

    final ad = ads.first;
    await prefs.setString(_prefsKey, today);
    await AdsService(client: client).recordEvent(ad.campaignId, 'impression');
    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) =>
          _PromoDialog(client: client, ad: ad, onOpen: onOpen),
    );
  } catch (_) {
    // A promo must never block the app; swallow every failure.
  }
}

String _todayKey() {
  final now = DateTime.now();
  final month = now.month.toString().padLeft(2, '0');
  final day = now.day.toString().padLeft(2, '0');
  return '${now.year}-$month-$day';
}

class _PromoDialog extends StatelessWidget {
  const _PromoDialog({
    required this.client,
    required this.ad,
    required this.onOpen,
  });

  final SupabaseClient client;
  final ActiveAd ad;
  final void Function(ActiveAd ad) onOpen;

  @override
  Widget build(BuildContext context) {
    final hasImage = ad.imagePath != null && ad.imagePath!.isNotEmpty;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasImage) SizedBox(height: 170, child: _adImage(client, ad)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _SponsoredPill(),
                  const SizedBox(height: 10),
                  Text(
                    ad.title,
                    style: const TextStyle(
                      color: _navy,
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                    ),
                  ),
                  if (ad.body.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      ad.body,
                      style: TextStyle(
                        color: _navy.withValues(alpha: 0.7),
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: _orange),
                      onPressed: () async {
                        await AdsService(client: client)
                            .recordEvent(ad.campaignId, 'click');
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        onOpen(ad);
                      },
                      child: Text(ad.ctaLabel ?? 'View offer'),
                    ),
                  ),
                  Align(
                    alignment: Alignment.center,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Not now'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
