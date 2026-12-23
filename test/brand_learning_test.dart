import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/brand_reader.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });
  for (final width in [245.0, 980.0]) {
    testWidgets(
      'Find approved entries, restore a correction and edit glossary at $width',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1150, 850);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        final w = Workspace(StockBook.empty());
        final mn = width == 245;
        w.mn = mn;
        Map<String, dynamic>? selected;
        Map<String, dynamic> translation(int index, String text) =>
            BrandProduct(
              title: 'Item $index',
              ref: 'Ref-$index',
              brand: 'Example',
              source: 'Sample $index',
            ).approval(en: 'Mixing tray', mn: text, mnName: 'Хавтан');
        approveBrandTranslation(w.translations, translation(0, 'Анхны текст'));
        approveBrandTranslation(w.translations, translation(0, 'Шинэ текст'));
        for (int i = 1; i <= 18; i++) {
          approveBrandTranslation(w.translations, translation(i, 'Бараа $i'));
        }
        await t.pumpWidget(
          MaterialApp(
            theme: appTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: BrandLearning(w, onReview: (row) => selected = row),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Finder key(String id) => find.byKey(ValueKey(id));
        Future<void> tap(Finder f) async {
          await t.ensureVisible(f.first);
          await t.pumpAndSettle();
          await t.tap(f.first);
          await t.pumpAndSettle();
        }

        Future<void> type(String id, String text) async {
          await t.enterText(key(id), text);
          await t.pumpAndSettle();
        }

        await type('learning-search', 'ref-0');
        await tap(find.text('Example · Item 0'));
        expect(selected?['mn'], 'Шинэ текст');
        await tap(key('learning-corrections'));
        await type('learning-search', 'Анхны');
        final restore = find.text(
          mn ? 'Өмнөх текстийг сэргээх' : 'Restore previous text',
        );
        await tap(restore);
        await tap(find.text(mn ? 'Болих' : 'Cancel'));
        expect(selected?['corrections'], hasLength(1));
        expect(w.translations.last['mn'], 'Шинэ текст');
        await tap(restore);
        await tap(key('learning-approve-restore'));
        expect(w.translations.first['mn'], 'Анхны текст');
        expect(w.translations.first['corrections'], hasLength(2));
        expect(w.translations, hasLength(19));
        await tap(key('learning-glossary'));
        await tap(key('glossary-add'));
        await type('glossary-en', 'mixing tray');
        await type('glossary-mn', 'хавтан');
        await tap(key('glossary-save'));
        expect(w.languageTerms.single['mn'], 'хавтан');
        await tap(find.text('mixing tray'));
        await type('glossary-mn', 'холих хавтан');
        await tap(key('glossary-save'));
        expect(w.languageTerms.single['mn'], 'холих хавтан');
        await tap(key('glossary-add'));
        await type('glossary-en', 'Mixing  Tray');
        await type('glossary-mn', 'шинэ хавтан');
        await tap(key('glossary-save'));
        expect(w.languageTerms, hasLength(1));
        expect(key('glossary-save'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
