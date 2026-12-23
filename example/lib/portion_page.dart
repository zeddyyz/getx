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
/// Each counter can send update() for any field. Only the serving counts
/// and the reactive unit preference affect the portion calculation.
class PortionPage extends StatelessWidget {
  const PortionPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pasta portions')),
        body: GetMultiController(builder: (context, ref) {
          final lunch = ref.select<ServingsController, int>(
            (c) => c.count,
            tag: 'lunch',
            create: ServingsController.new,
          );
          final dinner = ref.select<ServingsController, int>(
            (c) => c.count,
            tag: 'dinner',
            create: ServingsController.new,
          );
          final useOunces = ref.select<UnitsController, bool>(
            (c) => c.ounces.value,
            create: UnitsController.new,
          );
          final grams = (lunch + dinner) * 75;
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
              _Meal(
                label: 'Lunch',
                count: lunch,
                change: (by) =>
                    ref.read<ServingsController>(tag: 'lunch').change(by),
              ),
              _Meal(
                label: 'Dinner',
                count: dinner,
                change: (by) =>
                    ref.read<ServingsController>(tag: 'dinner').change(by),
              ),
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
  const _Meal({required this.label, required this.count, required this.change});
  final String label;
  final int count;
  final ValueChanged<int> change;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text('$label · $count')),
          IconButton(
            tooltip: 'Remove a $label serving',
            onPressed: count == 0 ? null : () => change(-1),
            icon: const Icon(Icons.remove),
          ),
          IconButton(
            tooltip: 'Add a $label serving',
            onPressed: () => change(1),
            icon: const Icon(Icons.add),
          ),
        ],
      );
}
