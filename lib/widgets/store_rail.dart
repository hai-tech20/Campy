import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/storage_service.dart';
import '../services/vendor_service.dart';
import 'cached_image.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// One store and a sample of its products, ready to render as a horizontal
/// shelf on the home feed.
class _ShopShelf {
  const _ShopShelf({required this.shop, required this.products});

  final VendorShop shop;
  final List<VendorProduct> products;
}

/// Store shelves for the home feed. Each store that has products gets its own
/// block: the store name (with a "View store" link on the opposite side) and a
/// horizontal, scrollable row of its products underneath. Hidden entirely while
/// there are no stores with products.
class HomeStoreRail extends StatefulWidget {
  const HomeStoreRail({
    super.key,
    required this.client,
    this.onOpenListing,
    this.onOpenStore,
  });

  final SupabaseClient client;

  /// Opens a store product (its listing id) from a product card.
  final Future<void> Function(String listingId)? onOpenListing;

  /// Opens the public storefront when "View store" is tapped.
  final void Function(VendorShop shop)? onOpenStore;

  @override
  State<HomeStoreRail> createState() => _HomeStoreRailState();
}

class _HomeStoreRailState extends State<HomeStoreRail> {
  late final Future<List<_ShopShelf>> _shelves = _loadShelves();

  Future<List<_ShopShelf>> _loadShelves() async {
    try {
      final vendor = VendorService(client: widget.client);
      final shops = await vendor.featuredShops(limit: 10);
      if (shops.isEmpty) return const [];

      // Fetch each store's products in parallel, then keep only stores that
      // actually have something to show so the home feed stays tidy.
      final productLists = await Future.wait([
        for (final shop in shops) vendor.productsForShop(shop.id),
      ]);
      final shelves = <_ShopShelf>[];
      for (var i = 0; i < shops.length; i++) {
        final products = productLists[i];
        if (products.isEmpty) continue;
        shelves.add(_ShopShelf(shop: shops[i], products: products));
        if (shelves.length >= 6) break;
      }
      return shelves;
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<_ShopShelf>>(
      future: _shelves,
      builder: (context, snapshot) {
        final shelves = snapshot.data ?? const <_ShopShelf>[];
        if (shelves.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 18),
            Text(
              'Stores',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
                color: _navy,
              ),
            ),
            for (final shelf in shelves) ...[
              const SizedBox(height: 16),
              _ShelfHeader(
                client: widget.client,
                shop: shelf.shop,
                onOpenStore: widget.onOpenStore,
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 196,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  itemCount: shelf.products.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final product = shelf.products[index];
                    return _ProductCard(
                      client: widget.client,
                      product: product,
                      onTap: widget.onOpenListing == null
                          ? null
                          : () => widget.onOpenListing!(product.id),
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ShelfHeader extends StatelessWidget {
  const _ShelfHeader({
    required this.client,
    required this.shop,
    required this.onOpenStore,
  });

  final SupabaseClient client;
  final VendorShop shop;
  final void Function(VendorShop shop)? onOpenStore;

  @override
  Widget build(BuildContext context) {
    final logo = shop.logoPath == null
        ? null
        : StorageService(client: client).publicUrl(shop.logoPath!);
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: SizedBox(
            width: 30,
            height: 30,
            child: logo == null
                ? _logoFallback()
                : CampyImage(
                    logo,
                    fit: BoxFit.cover,
                    errorWidget: _logoFallback(),
                  ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  shop.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: _navy,
                    fontSize: 16,
                  ),
                ),
              ),
              if (shop.isVerified)
                const Padding(
                  padding: EdgeInsets.only(left: 5),
                  child: Icon(Icons.verified_rounded, color: _teal, size: 15),
                ),
            ],
          ),
        ),
        const Spacer(),
        TextButton(
          onPressed: onOpenStore == null ? null : () => onOpenStore!(shop),
          style: TextButton.styleFrom(
            foregroundColor: _orange,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'View store',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  Widget _logoFallback() => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_navy, _teal],
      ),
    ),
    child: Icon(Icons.storefront_rounded, color: Colors.white54, size: 16),
  );
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.client,
    required this.product,
    required this.onTap,
  });

  final SupabaseClient client;
  final VendorProduct product;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final path = product.photoPath;
    final imageUrl = path == null
        ? null
        : StorageService(client: client).publicUrl(path);
    return SizedBox(
      width: 144,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 144,
                height: 116,
                child: imageUrl == null
                    ? _photoFallback(context)
                    : CampyImage(
                        imageUrl,
                        fit: BoxFit.cover,
                        errorWidget: _photoFallback(context),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              product.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.onSurface,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 2),
            SizedBox(
              width: 144,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  product.priceLabel,
                  maxLines: 1,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: _orange,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _photoFallback(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Center(
      child: Icon(
        Icons.image_outlined,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        size: 26,
      ),
    ),
  );
}
