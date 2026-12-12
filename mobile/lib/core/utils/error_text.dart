import '../strings/app_strings.dart';
import '../network/api_client.dart';

String apiErrorText(Object error) {
  if (error is! ApiException) return AppStrings.errGeneric;
  if (error.isNetwork) return AppStrings.errNoSignal;
  return switch (error.code) {
    'rate_limited' => AppStrings.errRateLimited,
    'posko_limit' => AppStrings.errPoskoLimit,
    'out_of_region' || 'bad_closure' => AppStrings.errOutsideRegion,
    'forum_closed' => AppStrings.errForumClosed,
    'duplicate_text' => AppStrings.errDuplicateText,
    'not_found' || 'forum_not_found' => AppStrings.errNotFound,
    _ => error.message.isNotEmpty ? error.message : AppStrings.errGeneric,
  };
}

List<String> splitNeeds(String needs) => needs
    .split(RegExp(r'[,;\n]'))
    .map((e) => e.trim().replaceFirst(RegExp(r'^[-•*]+\s*'), ''))
    .where((e) => e.isNotEmpty)
    .toList();

String poskoTypeLabel(String type, {bool nearest = false}) {
  if (nearest) return AppStrings.routeNearestPosko;
  return switch (type) {
    'posko' => AppStrings.poskoTypePosko,
    'shelter' => AppStrings.poskoTypeShelter,
    'assembly_point' => AppStrings.poskoTypeAssembly,
    'safe_point' => AppStrings.poskoTypeSafePoint,
    _ => AppStrings.routeSheetTitle,
  };
}

String needLabel(String need) => switch (need) {
  'accessible' => AppStrings.needAccessible,
  'water' => AppStrings.needWater,
  'toilet' => AppStrings.needToilet,
  'kitchen' => AppStrings.needKitchen,
  'power' => AppStrings.needPower,
  'medical' => AppStrings.needMedical,
  _ => need,
};
