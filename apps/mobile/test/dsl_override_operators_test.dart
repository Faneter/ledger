import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';

void main() {
  test('Flutter FFI engine supports = math expressions and +=, -=, *=, /= overrides', () {
    final engine = FlutterLedgerEngine(seedDemoData: true);

    final previewExpr = engine.previewDsl('牛奶 28 #饮食 + 晾衣架 12 #日用 = 50 - 15');
    final parsedExpr = previewExpr['parsed'] as Map<String, dynamic>;
    expect(parsedExpr['total_gross'], '40.00');
    expect(parsedExpr['total_net'], '35.00');
    expect(parsedExpr['payment_discount'], '5.00');

    final txSub = engine.recordFromDsl(
      '*MSPM0开发板 98 #电子 + 凑单零食 3 #饮食 -= 10',
      txDate: '2026-12-18',
    );
    final hSub = txSub['header'] as Map<String, dynamic>;
    final itemsSub = txSub['items'] as List<dynamic>;
    expect(hSub['allocation_mode'], 'PRIMARY_ITEM');
    expect(hSub['total_gross'], '101.00');
    expect(hSub['total_net'], '91.00');
    expect(hSub['payment_discount'], '10.00');
    expect((itemsSub[0] as Map<String, dynamic>)['item_net'], '88.00');
    expect((itemsSub[1] as Map<String, dynamic>)['item_net'], '3.00');

    final txMul = engine.recordFromDsl('商品 300 *= 2 / 3', txDate: '2026-12-18');
    final hMul = txMul['header'] as Map<String, dynamic>;
    expect(hMul['total_gross'], '300.00');
    expect(hMul['total_net'], '200.00');
    expect(hMul['payment_discount'], '100.00');

    final txAdd = engine.recordFromDsl(
      '汉堡 20 #饮食 + 可乐 5 #饮食 += 3',
      txDate: '2026-12-18',
    );
    final hAdd = txAdd['header'] as Map<String, dynamic>;
    expect(hAdd['total_gross'], '25.00');
    expect(hAdd['total_net'], '28.00');
    expect(hAdd['payment_discount'], '-3.00');

    final txDiv = engine.recordFromDsl('火锅 120 + 饮料 30 /= 2', txDate: '2026-12-18');
    final hDiv = txDiv['header'] as Map<String, dynamic>;
    expect(hDiv['total_gross'], '150.00');
    expect(hDiv['total_net'], '75.00');
    expect(hDiv['payment_discount'], '75.00');
  });
}
