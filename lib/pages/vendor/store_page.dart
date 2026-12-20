import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/storage_service.dart';
import '../../services/vendor_service.dart';
import '../../widgets/cached_image.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// A public storefront: anyone can view a vendor's shop and its products.
///
/// Reachable from a listing ("View store") via [VendorService.shopIdForListing]
/// and rendered for the id in [shopId]. Pass [initialShop] when the caller
/// already has the shop loaded to avoid an extra fetch and a blank header.
class StorePage extends StatefulWidget {
  const StorePage({
    super.key,
    required this.shopId,
    this.initialShop,
    this.onOpenListing,
    this.onMessageSeller,
  });

  final String shopId;
  final VendorShop? initialShop;
  final Future<void> Function(String listingId)? onOpenListing;
  final Future<void> Function(String sellerId, String sellerName)? onMessageSeller;

  @override
  State<StorePage> createState() => _StorePageState();
}

class _StorePageState extends State<StorePage> {
  late final SupabaseClient _client = Supabase.instance.client;
  late final VendorService _vendor = VendorService(client: _client);
  late final StorageService _storage = StorageService(client: _client);

  VendorShop? _shop;
  List<VendorProduct> _products = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _shop = widget.initialShop;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final shop = _shop ?? await _vendor.shopById(widget.shopId);
      final products = await _vendor.productsForShop(widget.shopId);
      if (!mounted) return;
      setState(() {
        _shop = shop;
        _products = products;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  TextStyle? get _subtle => Theme.of(context).textTheme.bodyMedium?.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );

  // --- Contact actions ----------------------------------------------------

  Future<void> _call(String number) =>
      _launch(Uri(scheme: 'tel', path: number.trim()));


  Future<void> _launch(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Could not open: $error')));
    }
  }

  // --- Build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_shop?.name.isEmpty ?? true ? 'Store' : _shop!.name)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return _emptyState(
        Icons.storefront_outlined,
        'Could not load this store',
        error,
      );
    }
    final shop = _shop;
    if (shop == null) {
      return _emptyState(
        Icons.storefront_outlined,
        'Store not found',
        'This shop may have been removed.',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
      children: [
        _header(shop),
        const SizedBox(height: 44),
        _nameBlock(shop),
        if (shop.about.trim().isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(shop.about, style: Theme.of(context).textTheme.bodyMedium),
        ],
        const SizedBox(height: 16),
        _contactBlock(shop),
        const SizedBox(height: 24),
        Text(
          'Products (${_products.length})',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 12),
        if (_products.isEmpty)
          _emptyState(
            Icons.inventory_2_outlined,
            'No products yet',
            'This shop has not listed anything yet. Check back soon.',
          )
        else
          _productGrid(),
      ],
    );
  }

  Widget _header(VendorShop shop) {
    final hasBanner = shop.bannerPath != null && shop.bannerPath!.isNotEmpty;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 3 / 1,
            child: hasBanner
                ? CampyImage(
                    _storage.publicUrl(shop.bannerPath!),
                    fit: BoxFit.cover,
                  )
                : Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [_navy, _teal],
                      ),
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.storefront,
                        size: 56,
                        color: Colors.white38,
                      ),
                    ),
                  ),
          ),
        ),
        Positioned(left: 16, bottom: -32, child: _logoAvatar(shop)),
      ],
    );
  }

  Widget _logoAvatar(VendorShop shop) {
    final hasLogo = shop.logoPath != null && shop.logoPath!.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Theme.of(context).colorScheme.surface,
      ),
      child: CircleAvatar(
        radius: 36,
        backgroundColor: _orange.withValues(alpha: 0.12),
        backgroundImage: hasLogo
            ? campyImageProvider(_storage.publicUrl(shop.logoPath!))
            : null,
        child: hasLogo ? null : const Icon(Icons.storefront, color: _orange),
      ),
    );
  }

  Widget _nameBlock(VendorShop shop) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            shop.name,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        if (shop.isVerified) ...[
          const SizedBox(width: 8),
          _chip('Verified', Colors.green, Icons.verified),
        ],
      ],
    );
  }

  Widget _contactBlock(VendorShop shop) {
    final phone = shop.phone?.trim();
    final hours = shop.hours?.trim();
    if ((phone == null || phone.isEmpty) &&
        (shop.ownerId.isEmpty || widget.onMessageSeller == null) &&
        (hours == null || hours.isEmpty)) {
      return const SizedBox.shrink();
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          children: [
            if (phone != null && phone.isNotEmpty)
              _infoRow(
                Icons.call_outlined,
                phone,
                onTap: () => _call(phone),
              ),
            if (shop.ownerId.isNotEmpty && widget.onMessageSeller != null)
              _infoRow(
                Icons.chat_outlined,
                'Message seller',
                onTap: () => widget.onMessageSeller!(shop.ownerId, shop.name),
              ),
            if (hours != null && hours.isNotEmpty)
              _infoRow(Icons.schedule_outlined, hours),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String text, {VoidCallback? onTap}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: Row(
        children: [
          Icon(icon, size: 18, color: _teal),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
          ),
          if (onTap != null)
            Icon(
              Icons.chevron_right,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
        ],
      ),
    ),
  );

  Widget _productGrid() => GridView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 240,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 0.78,
    ),
    itemCount: _products.length,
    itemBuilder: (context, index) => _productCard(_products[index]),
  );

  Widget _productCard(VendorProduct product) {
    final theme = Theme.of(context);
    final hasPhoto = product.photoPath != null && product.photoPath!.isNotEmpty;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpenListing == null
            ? null
            : () => widget.onOpenListing!(product.id),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: hasPhoto
                ? CampyImage(
                    _storage.publicUrl(product.photoPath!),
                    fit: BoxFit.cover,
                  )
                : Container(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.image_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        product.priceLabel,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _orange,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (product.isBoosted) _promotedBadge(),
                  ],
                ),
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }

  Widget _promotedBadge() => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: _orange.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
    ),
    child: const Text(
      'Promoted',
      style: TextStyle(color: _orange, fontWeight: FontWeight.w800, fontSize: 10),
    ),
  );

  Widget _chip(String label, Color color, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ],
    ),
  );

  Widget _emptyState(IconData icon, String title, String message) => Padding(
    padding: const EdgeInsets.only(top: 32),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(icon, size: 36, color: _teal),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w900),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(message, textAlign: TextAlign.center, style: _subtle),
          ],
        ),
      ),
    ),
  );
}
