import 'dart:io';

class PortRule {
  const PortRule(this.device, this.name, this.local, this.address, this.target);
  final String device, name, address;
  final int local, target;
  String get key => '$device/$local';

  bool get valid =>
      device.isNotEmpty &&
      name.trim().isNotEmpty &&
      name.length <= 80 &&
      local > 0 &&
      local < 65536 &&
      target > 0 &&
      target < 65536 &&
      address.length <= 253 &&
      (InternetAddress.tryParse(address) != null ||
          address
              .split('.')
              .every(
                (label) =>
                    RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$')
                        .hasMatch(label),
              ));

  Map<String, Object> toJson() => {
    'device': device,
    'name': name,
    'local': local,
    'address': address,
    'target': target,
  };
  static PortRule? parse(Object? raw) {
    if (raw case {
      'device': String device,
      'name': String name,
      'local': int local,
      'address': String address,
      'target': int target,
    }) {
      final rule = PortRule(device, name, local, address, target);
      if (rule.valid) return rule;
    }
    return null;
  }
}
