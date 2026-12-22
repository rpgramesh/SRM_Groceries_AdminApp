// Tiny product/category images shared by Customer and Admin.
// Real product photo only when Firestore imageUrl is set by owner/Admin;
// otherwise the exact Kisaan Foods logo is the fallback. No internet
// photos are downloaded or guessed.

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'models.dart';

String categoryEmoji(String category) {
  switch (category) {
    case 'Atta & Rice':
      return '\u{1F33E}';
    case 'Spices & Masala':
      return '\u{1F336}\uFE0F';
    case 'Dairy & Fresh':
      return '\u{1F95B}';
    case 'Snacks & Biscuits':
      return '\u{1F36A}';
    case 'Frozen':
      return '\u2744\uFE0F';
    case 'Fresh Vegetables':
      return '\u{1F966}';
    case 'Tea/Coffee & Drinks':
      return '\u2615';
    case 'Household':
      return '\u{1F9F4}';
    case 'Festival':
      return '\u{1FA94}';
    default:
      return '\u{1F6D2}';
  }
}

class ProductThumb extends StatelessWidget {
  const ProductThumb({
    super.key,
    this.product,
    this.imageUrl,
    this.emoji,
    this.category,
    this.size = 40,
  });

  final Product? product;
  final String? imageUrl;
  final String? emoji;
  final String? category;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = (imageUrl ?? product?.imageUrl ?? '').trim();
    final mark = (emoji ?? product?.emoji ?? '').trim().isNotEmpty
        ? (emoji ?? product!.emoji)
        : categoryEmoji(category ?? product?.category ?? '');
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: const Color(0xFFE3D5B8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (url.startsWith('http'))
            Image.network(
              url,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => _logo(),
              loadingBuilder: (context, child, progress) =>
                  progress == null ? child : _logo(),
            )
          else
            _logo(),
          Positioned(
            right: 1,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(mark, style: TextStyle(fontSize: size * 0.32)),
            ),
          ),
        ],
      ),
    );
  }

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
  });
  final String category;
  final bool selected;
  final ValueChanged<bool> onSelected;
  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      avatar: CircleAvatar(
        backgroundColor: Colors.white,
        child: Text(categoryEmoji(category),
            style: const TextStyle(fontSize: 13)),
      ),
      label: Text(category),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
