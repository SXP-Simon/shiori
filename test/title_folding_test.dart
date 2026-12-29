import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/title_folding.dart';

void main() {
  test(
    'width normalization leaves script, spaces and sequel punctuation intact',
    () {
      const title = 'Ｒｅ：藥師　第２話！！【ＯＶＡ】';
      expect(foldTitleText(title), 'Re:藥師　第2話!!【OVA】');
      expect(foldTitleText(title, foldHan: true), 'Re:药师　第2话!!【OVA】');
      expect(foldTitleText(''), '');
    },
  );

  test('Han pairs do not split supplementary characters or consume marks', () {
    expect(
      foldTitleText('𠮷と蓮・刀劍神域✨👩‍💻發髮齡', foldHan: true),
      '𠮷と莲・刀剑神域✨👩‍💻发发龄',
    );
    expect(
      foldTitleText('Café e\u0301 Ⅲ ｶﾅ', foldHan: true),
      'Café e\u0301 Ⅲ ｶﾅ',
    );
  });

  test('common author Han variants fold cleanly', () {
    expect(foldTitleText('高橋・澤村・東野・鎌池・鴨志田', foldHan: true), '高桥・泽村・东野・镰池・鸭志田');
    expect(foldTitleText('櫻井・渡邊・濱崎・齊藤', foldHan: true), '樱井・渡边・滨崎・齐藤');
  });
}
