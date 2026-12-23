import 'package:flutter/material.dart';
import 'package:get/get.dart';

class ServingsController extends GetxController {
  int count = 1;

  void change(int by) {
    if (count + by < 0) return;
    count += by;
    update();
  }
}

class UnitsController extends RxController {
  final ounces = false.obs;
}

/// Pushing this page twice creates independent sets of controllers.
/// Switching units uses Rx. Both serving counters use update().
class PortionPage extends StatelessWidget {
  const PortionPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pasta portions')),
        body: GetMultiController(builder: (context, ref) {
          final lunch = ref.watch<ServingsController>(
            tag: 'lunch',
            create: ServingsController.new,
          );
          final dinner = ref.watch<ServingsController>(
            tag: 'dinner',
            create: ServingsController.new,
          );
          final units = ref.watch<UnitsController>(create: UnitsController.new);
          final grams = (lunch.count + dinner.count) * 75;
          final useOunces = units.ounces.value;
          final amount = useOunces
              ? '${(grams / 28.3495).toStringAsFixed(1)} oz'
              : '$grams g';

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Dry pasta: $amount',
                  style: Theme.of(context).textTheme.headlineSmall),
              const Text('Allow 75 g per serving.'),
              const SizedBox(height: 20),
              _Meal(label: 'Lunch', controller: lunch),
              _Meal(label: 'Dinner', controller: dinner),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show ounces'),
                value: useOunces,
                onChanged: (value) =>
                    ref.read<UnitsController>().ounces.value = value,
              ),
            ],
          );
        }),
      );
}

class _Meal extends StatelessWidget {
  const _Meal({required this.label, required this.controller});
  final String label;
  final ServingsController controller;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text('$label · ${controller.count}')),
          IconButton(
            tooltip: 'Remove a $label serving',
            onPressed:
                controller.count == 0 ? null : () => controller.change(-1),
            icon: const Icon(Icons.remove),
          ),
          IconButton(
            tooltip: 'Add a $label serving',
            onPressed: () => controller.change(1),
            icon: const Icon(Icons.add),
          ),
        ],
      );
}
