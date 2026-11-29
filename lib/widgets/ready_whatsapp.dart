import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/whatsapp_service.dart';
import 'common.dart';

/// Sends the "device is ready" WhatsApp message straight away - no questions
/// asked and no bill details in the text.
Future<void> sendReadyWhatsApp(BuildContext context, JobDetail d,
    {VoidCallback? onPendingBill}) async {
  if (!WhatsAppService.enabled) {
    toast(context, 'WhatsApp is turned off. Enable it in Settings > Email & WhatsApp.',
        error: true);
    return;
  }
  if (WhatsAppService.normalizePhone(d.customer.phone) == null) {
    toast(context, '${d.customer.name} has no valid phone number for WhatsApp.',
        error: true);
    return;
  }
  final res = await WhatsAppService.notify(d, 'ready');
  if (context.mounted) toast(context, res.message, error: !res.ok);
}
