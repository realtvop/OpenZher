class HouseInfo {
  final String houseCode;
  final String houseName;
  final String buildingCode;
  final String buildingName;
  final String projectCode;
  final String projectName;
  final String streetCode;

  const HouseInfo({
    required this.houseCode,
    required this.houseName,
    required this.buildingCode,
    required this.buildingName,
    required this.projectCode,
    required this.projectName,
    this.streetCode = '',
  });

  String get displayLabel {
    if (projectName.isNotEmpty && houseName.startsWith(projectName)) {
      final shortHouse = houseName.substring(projectName.length).trim();
      if (shortHouse.isNotEmpty) {
        return '$projectName · $shortHouse';
      }
    }
    if (projectName.isNotEmpty && houseName.isNotEmpty) {
      return '$projectName · $houseName';
    }
    return houseName.isNotEmpty ? houseName : projectName;
  }
}
