import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/scan_record.dart';

class ScanTile extends StatelessWidget {
  final ScanRecord record;
  final VoidCallback onDelete;
  const ScanTile({super.key, required this.record, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: record.visible ? Colors.green : Colors.grey,
          child: const Icon(Icons.qr_code, color: Colors.white),
        ),
        title: Text('${record.nombre} ${record.apellido}'),
        subtitle: Text('${record.direccion}\n${record.telefono}'),
        isThreeLine: true,
        trailing: IconButton(
          icon: const Icon(Icons.delete, color: Colors.red),
          onPressed: onDelete,
        ),
        onTap: () {
          if (record.telefono.isNotEmpty) {
            launchUrl(Uri.parse('tel:${record.telefono}'));
          }
        },
      ),
    );
  }
}