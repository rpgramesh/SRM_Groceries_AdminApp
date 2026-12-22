// Relevant product illustration mapping, identical in Customer and Admin.
//
// Priority in ProductThumb:
// 1. Owner/Admin real product photo (Firestore imageUrl, http).
// 2. Relevant bundled illustration below (assets/images/products/*.png),
//    drawn locally with generic labels - no brand logos, no internet photos.
// 3. Kisaan Foods company logo, only when nothing relevant matches.

String _asset(String type) => 'assets/images/products/$type.png';

/// Returns the relevant illustration asset for a product, or null when
/// no relevant illustration exists (caller then shows the company logo).
String? relevantProductAsset({
  String? name,
  String? category,
  String? imageAsset,
}) {
  final saved = (imageAsset ?? '').trim();
  if (saved.startsWith('assets/images/products/')) return saved;
  final n = (name ?? '').toLowerCase();
  final c = (category ?? '').toLowerCase();
  bool has(List<String> words) => words.any(n.contains);

  // Specific products first, so e.g. multigrain atta never gets plain
  // atta and Dabur Honey never gets a generic drink image.
  if (has(['sambar'])) return _asset('sambar_powder');
  if (has(['multigrain'])) return _asset('multigrain_atta');
  if (has(['sharbati'])) return _asset('wheat_atta');
  if (has(['honey'])) return _asset('honey');
  if (has(['chyawan'])) return _asset('chyawanprash');
  if (has(['juice'])) return _asset('fruit_juice');
  if (has(['salt'])) return _asset('salt');
  if (has(['chilli', 'mirch'])) return _asset('chilli_powder');
  if (has(['masala'])) return _asset('masala');
  if (has(['sabudana papad', 'papad'])) return _asset('papad');
  if (has(['sabudana'])) return _asset('sabudana');
  if (has(['samak', 'samo', 'moraiyo', 'moriya'])) {
    return _asset('fasting_rice');
  }
  if (has(['rajgira', 'kuttu', 'singharra', 'buckwheat', 'amaranth'])) {
    return _asset('fasting_flour');
  }
  if (has(['atta', 'flour'])) return _asset('atta');
  if (has(['rice'])) return _asset('rice');
  if (has(['dal', 'lentil'])) return _asset('dal');
  if (has(['curd'])) return _asset('curd');
  if (has(['yogurt', 'yoghurt']) && has(['drink'])) {
    return _asset('yogurt_drink');
  }
  if (has(['yogurt', 'yoghurt', 'activia', 'danoninho'])) {
    return _asset('yogurt');
  }
  if (has(['yakult'])) return _asset('yogurt_drink');
  if (has(['milk'])) return _asset('milk');
  if (has(['ghee'])) return _asset('ghee');
  if (has(['kulcha'])) return _asset('kulcha');
  if (has(['bread', 'pao', 'buns'])) return _asset('bread');
  if (has(['chocolate cake'])) return _asset('chocolate_cake');
  if (has(['vanilla cake'])) return _asset('vanilla_cake');
  if (has(['red velvet'])) return _asset('red_velvet_cake');
  if (has(['cake'])) return _asset('cake');
  if (has(['egg'])) return _asset('eggs');
  if (has(['cookie'])) return _asset('cookies');
  if (has(['cracker', 'monaco'])) return _asset('crackers');
  if (has(['biscuit', 'parle', 'oreo', 'digestive', 'chocobakes'])) {
    return _asset('biscuits');
  }
  if (has(['chips', 'kurkure', "lay's", 'lays'])) return _asset('chips');
  if (has(['noodle', 'maggi'])) return _asset('noodles');
  if (has(['mathi', 'mathri', 'feniya'])) return _asset('mathi');
  if (has(['sweets', 'mithai'])) return _asset('sweets');
  if (has(['candy'])) return _asset('candy');
  if (has(['samosa'])) return _asset('samosa');
  if (has(['paratha'])) return _asset('paratha');
  if (has(['tomato'])) return _asset('tomato');
  if (has(['lettuce', 'iceberg'])) return _asset('lettuce');
  if (has(['pepper', 'capsicum'])) return _asset('peppers');
  if (has(['leafy', 'spinach', 'greens'])) return _asset('leafy_greens');
  if (has(['strawberr'])) return _asset('strawberry');
  if (has(['banana'])) return _asset('banana');
  if (has(['apple'])) return _asset('apple');
  if (has(['horlicks', 'health drink', 'malt'])) {
    return _asset('health_drink');
  }
  if (has(['tea'])) return _asset('tea');
  if (has(['coffee', 'frappuccino', 'nescafe'])) {
    return _asset('coffee_can');
  }
  if (has(['energy', 'monster', 'prime hydration'])) {
    return _asset('energy_drink');
  }
  if (has(['mountain dew', 'soda', 'cola', 'soft drink'])) {
    return _asset('soda');
  }
  if (has(['oil'])) return _asset('cooking_oil');
  if (has(['detergent', 'tide', 'washing'])) return _asset('detergent');
  if (has(['rakhi'])) return _asset('rakhi');
  if (has(['toran'])) return _asset('toran');
  if (has(['chunri', 'chunni'])) return _asset('chunri');
  if (has(['kumkum'])) return _asset('kumkum');
  if (has(['bangle'])) return _asset('bangles');
  if (has(['puja thali', 'thali'])) return _asset('puja_thali');
  if (has(['painted']) && has(['diya', 'matki'])) {
    return _asset('painted_diya');
  }
  if (has(['diya'])) return _asset('diya');
  if (has(['decorated']) && has(['pot', 'matki'])) {
    return _asset('decorated_pot');
  }
  if (has(['garland'])) return _asset('garland');
  if (has(['rangoli'])) return _asset('rangoli');

  // Category fallbacks: still a relevant grocery illustration, not logo.
  switch (c) {
    case 'atta & rice':
      return _asset('atta');
    case 'spices & masala':
      return _asset('masala');
    case 'dairy & fresh':
      return _asset('milk');
    case 'snacks & biscuits':
      return _asset('biscuits');
    case 'frozen':
      return _asset('paratha');
    case 'fresh vegetables':
      return _asset('leafy_greens');
    case 'tea/coffee & drinks':
      return _asset('tea');
    case 'household':
      return _asset('cooking_oil');
    case 'festival':
      return _asset('diya');
  }
  return null;
}
