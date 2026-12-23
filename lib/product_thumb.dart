// Tiny product/category images shared by Customer and Admin.
// Priority: owner/Admin real product photo (Firestore imageUrl), then
// the relevant bundled product illustration (honey jar for Dabur Honey,
// juice bottle for Fruit Juices, sambar packet for Aachi Sambar...),
// and the Kisaan Foods company logo ONLY when no relevant image exists.
// No internet photos are downloaded or guessed.

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'models.dart';
import 'product_images.dart';

String categoryEmoji(String category) =>
    defaultCategoryEmoji(category);

class ProductThumb extends StatelessWidget {
  const ProductThumb({
    super.key,
    this.product,
    this.imageUrl,
    this.imageAsset,
    this.name,
    this.emoji,
    this.category,
    this.size = 40,
  });

  final Product? product;
  final String? imageUrl;
  final String? imageAsset;
  final String? name;
  final String? emoji;
  final String? category;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = (imageUrl ?? product?.imageUrl ?? '').trim();
    final asset = relevantProductAsset(
      name: name ?? product?.name,
      category: category ?? product?.category,
      imageAsset: imageAsset ?? product?.imageAsset,
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: const Color(0xFFE3D5B8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.startsWith('http')
          ? Image.network(
              url,
              fit: BoxFit.cover,
              // Real photo failed: relevant illustration, not logo first.
              errorBuilder: (context, error, stackTrace) =>
                  asset == null ? _logo() : _illustration(asset),
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : const Center(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            )
          : asset == null
              ? _logo()
              : _illustration(asset),
    );
  }

  Widget _illustration(String asset) => Image.asset(
        asset,
        fit: BoxFit.cover,
        semanticLabel: 'Product illustration',
        errorBuilder: (context, error, stackTrace) => _logo(),
      );

  Widget _logo() => Padding(
        padding: const EdgeInsets.all(2),
        child: Image.asset(
          'assets/images/kisaan_logo.png',
          fit: BoxFit.contain,
          semanticLabel: 'Kisaan Foods logo',
          errorBuilder: (context, error, stackTrace) => const Center(
            child: Text('KF',
                style: TextStyle(color: kGreen, fontWeight: FontWeight.w900)),
          ),
        ),
      );
}

class OrderItemThumb extends StatelessWidget {
  const OrderItemThumb({super.key, required this.item, this.size = 36});
  final OrderItem item;
  final double size;
  @override
  Widget build(BuildContext context) => ProductThumb(
        imageUrl: item.imageUrl,
        imageAsset: item.imageAsset,
        name: item.name,
        emoji: item.emoji,
        category: item.category,
        size: size,
      );
}

/// Category chip with a tiny category image/icon in front of the name.
class CategoryImageChip extends StatelessWidget {
  const CategoryImageChip({
    super.key,
    required this.category,
    required this.selected,
    required this.onSelected,
    this.emoji,
    this.label,
  });
  final String category;
  final String? emoji;
  final String? label;
  final bool selected;
  final ValueChanged<bool> onSelected;
  IconData get _icon {
    final value = category.toLowerCase();
    if (value == 'all') return Icons.grid_view_rounded;
    if (value.contains('atta') || value.contains('rice')) {
      return Icons.rice_bowl_outlined;
    }
    if (value.contains('spice') || value.contains('masala')) {
      return Icons.local_fire_department_outlined;
    }
    if (value.contains('dairy') || value.contains('fresh')) {
      return Icons.egg_alt_outlined;
    }
    if (value.contains('snack') || value.contains('biscuit')) {
      return Icons.cookie_outlined;
    }
    if (value.contains('frozen')) return Icons.ac_unit;
    if (value.contains('vegetable')) return Icons.eco_outlined;
    if (value.contains('tea') || value.contains('coffee') ||
        value.contains('drink')) {
      return Icons.local_cafe_outlined;
    }
    if (value.contains('household')) return Icons.cleaning_services_outlined;
    if (value.contains('festival')) return Icons.celebration_outlined;
    if (value.contains('vessel') || value.contains('plate') ||
        value.contains('kitchen') || value.contains('cookware')) {
      return Icons.dinner_dining_outlined;
    }
    if (value.contains('fruit')) return Icons.apple_outlined;
    return Icons.shopping_basket_outlined;
  }

  @override
  Widget build(BuildContext context) {
    // Material icon instead of emoji text: Flutter Web can warn about
    // missing Noto emoji glyphs (variation selectors) and that warning
    // can mask the real layout error behind a DiagnosticsNode JS error.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240, minHeight: 36),
      child: ChoiceChip(
        avatar: CircleAvatar(
          radius: 12,
          backgroundColor: Colors.white,
          child: Icon(_icon, size: 15, color: kGreen),
        ),
        label: Text(
          label ?? category,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        selected: selected,
        onSelected: onSelected,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

/// Offer banner image. Priority: Admin custom image URL first,
/// shown full-width with BoxFit.cover (no white side bars).
/// If there is no custom image, or it cannot load (webpage link,
/// hotlink block, 404), there is NO big banner: Customer cards
/// show only their compact product thumb. Admin preview passes
/// [compactFallback] to see that same compact product thumb.
/// [onStatus] reports load success/failure for the Admin preview
/// so it never claims "custom preview" while showing the product.
class OfferImage extends StatefulWidget {
  const OfferImage({
    super.key,
    required this.offer,
    this.product,
    this.height = 132,
    this.compactFallback = false,
    this.onStatus,
  });

  final Offer offer;
  final Product? product;
  final double height;
  final bool compactFallback;
  final void Function(String url, bool loaded)? onStatus;

  @override
  State<OfferImage> createState() => _OfferImageState();
}

class _OfferImageState extends State<OfferImage> {
  String? _failedUrl;

  void _report(String url, bool loaded) {
    final callback = widget.onStatus;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      callback(url, loaded);
    });
  }

  Widget _compactFallback() {
    if (!widget.compactFallback) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: ProductThumb(
        product: widget.product,
        imageAsset: widget.offer.imageAsset,
        name: widget.product?.name ?? widget.offer.title,
        category: widget.product?.category,
        size: 64,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customUrl = widget.offer.effectiveCustomImageUrl;
    if (customUrl == null ||
        directImageUrlError(customUrl) != null ||
        _failedUrl == customUrl) {
      return _compactFallback();
    }
    return Container(
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFF3E8C8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE3D5B8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.network(
        customUrl,
        fit: BoxFit.cover,
        width: double.infinity,
        height: widget.height,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame != null) _report(customUrl, true);
          return child;
        },
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
        errorBuilder: (context, error, stackTrace) {
          _report(customUrl, false);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _failedUrl != customUrl) {
              setState(() => _failedUrl = customUrl);
            }
          });
          return _compactFallback();
        },
      ),
    );
  }
}
