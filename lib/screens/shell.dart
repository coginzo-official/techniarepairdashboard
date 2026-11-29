import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../widgets/common.dart';
import '../widgets/login_assets.dart';
import 'customers_screen.dart';
import 'dashboard_screen.dart';
import 'new_repair_screen.dart';
import 'payments_screen.dart';
import 'receipts_screen.dart';
import 'settings_screen.dart';
import 'status_screen.dart';

class Shell extends StatelessWidget {
  const Shell({super.key});

  static const _items = <(IconData, String)>[
    (Icons.dashboard_outlined, 'Dashboard'),
    (Icons.add_circle_outline, 'New Repair'),
    (Icons.people_outline, 'Customers'),
    (Icons.build_outlined, 'Repair Status'),
    (Icons.payments_outlined, 'Payments & Billing'),
    (Icons.receipt_long_outlined, 'Receipts'),
    (Icons.settings_outlined, 'Settings'),
  ];

  Widget _page(int i) {
    switch (i) {
      case 0:
        return const DashboardScreen();
      case 1:
        return const NewRepairScreen();
      case 2:
        return const CustomersScreen();
      case 3:
        return const StatusScreen();
      case 4:
        return const PaymentsScreen();
      case 5:
        return const ReceiptsScreen();
      default:
        return const SettingsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.instance;
    final db = AppDb.instance;
    return ListenableBuilder(
      listenable: nav,
      builder: (_, __) => Scaffold(
        body: Row(children: [
          Container(
            width: 230,
            color: kNavy,
            child: Column(children: [
              const SizedBox(height: 20),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  ClipOval(
                    child: Image.memory(kLoginLogo,
                        width: 38, height: 38, fit: BoxFit.cover, filterQuality: FilterQuality.high),
                  ),
                  const SizedBox(width: 10),
                  const Text('TECHNIA',
                      style: TextStyle(
                          color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                ]),
              ),
              const SizedBox(height: 20),
              for (var i = 0; i < _items.length; i++)
                _NavTile(
                    icon: _items[i].$1,
                    label: _items[i].$2,
                    selected: nav.index == i,
                    onTap: () => nav.go(i)),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  const CircleAvatar(
                      radius: 16, backgroundColor: kBlue,
                      child: Icon(Icons.person, size: 18, color: Colors.white)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(nav.user,
                          style: const TextStyle(color: Colors.white70))),
                  IconButton(
                      tooltip: 'Logout',
                      onPressed: nav.logout,
                      icon: const Icon(Icons.logout, color: Colors.white70, size: 20)),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: Column(children: [
              Container(
                height: 56,
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  Text(db.setting('shop_name'),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: () => nav.go(kScrNewRepair),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New Repair'),
                    style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                  ),
                ]),
              ),
              const Divider(height: 1),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: KeyedSubtree(
                      key: ValueKey('${nav.index}-${nav.refresh}'),
                      child: _page(nav.index)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _NavTile(
      {required this.icon, required this.label, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    child: Material(
      color: selected ? kBlue : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 12),
            Text(label,
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400)),
          ]),
        ),
      ),
    ),
  );
}