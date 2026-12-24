提示されたMT5 EA（`DD_EA_nanpin_roll_MT5_20261113.mq5`）のレビュー結果です。コードの編集は行っていません。

---

### 1. 構成の要約
- **基本構成**: ヘッジング口座前提のナンピン系EA（自動モード `ModeAutoEt` ／裁量モード `ModeSairyo`）。東京（07:00–15:00）・ロンドン（15:00–21:00）・NY（21:00–06:00）の3時間帯別にパラメータを持つ。マジック番号は基準値＋連番（1〜200）で管理。
- **エントリー条件（1st）**: 自動モード・稼働時間帯・インジケーター取得成功（`gIndOK`）・同方向自社ポジ0本が条件。`SwRSI_F` / `SwBB_F` のON/OFFに応じて、RSI単独、BB単独、または両方（`||` と `&&` の組合せ）で `FgEtryB/S = "Go"` とし成行発注。
  - **裁量ロック**: `SwSairyoLock==ModeONN` 時、同方向に他マジック番号（裁量含む）のポジがあれば自動の1st新規を停止（ナンピンは継続）。
  - **ナンピン条件**: `0 < gFNum < gNpnMaxNum` で、買いは `xAsk < 最安値 - ナンピン幅`、売りは `最高値 + ナンピン幅 < xBid` かつ最終建玉時刻から `gNpnInhTime` 分経過時。稼働時間外（`StpTime`）でもナンピンは止まらない（ロールオーバー前と緊急停止ボタンON時のみ停止）。
- **決済条件**:
  - **TP（指値）**: ポジション数変化時等に、同方向の全ポジのTPをロット加重平均建値 `gAvePrice ± (tTPPoint/tKeisuu)/gFNum` へ一括更新（1ポジ時は `g1PosiTP`、2ポジ以上は段階別 `gTotalTP`）。※ロットが不均一な場合、合計損益（通貨・ロット加重ポイント）は一定にならない。
  - **ロールオーバー前決済**: 日本時間の夏05:59／冬06:59の `IptRollCloseBefore` 分前から、`POSITION_PROFIT + POSITION_SWAP > 0` の個別ポジのみ成行決済（含み損ポジは残る）。
  - **合計損切り（ポイント）**: 2ポジ以上かつ `gTotalSL != 0` で `gPrftPoint <= gTotalSL` のとき全決済。※符号反転していないため、誤って正の値を入れると即決済されうる。
  - **金額損切り**: 1ポジ以上かつ `IptSLGaku != 0` で `gPrftCrcy < -MathAbs(IptSLGaku)` のとき全決済。※`gPrftCrcy` は `POSITION_PROFIT` のみ集計しており、**スワップと手数料は含まない**。
- **ロット計算**: 1stは時間帯別の `IptLotsB*/S*`。ナンピンはA（固定加算: 1stロット帯に応じ1.0/0.1/0.01）、B（直前ロット×倍率）、C（基準ロット×`gMagnif`×倍率、`tNum>=30` と `tNum>=3` の分岐が同じ `tNum-1` で重複）、D（1stと同ロット）。算出後に `SYMBOL_VOLUME_MAX` → `gMaxLots` → 買い売り別最大ロット `gMaxLotDirB/S` で上限クランプし、`NormalizeDouble(tLot, 2)`。
- **リスク管理**: 最大ナンピン回数、最大ロット制限（全体・買い売り別）、ナンピンインターバル、ポイント/金額SL、裁量ロック、緊急停止ボタン（GlobalVariable永続化）、ロールオーバー前利益決済を備える。
  - **要注意バグ**: `ParameterFunc()` の先頭で毎回 `SwNpnMode_F` やRSI/BB設定を**東京時間の値にリセット**しているため、ロンドン/NY時間に保有したポジションは次ティックから `FgSlctR/N=false` になり、**東京時間のナンピンパターン・指標設定で動作する**。また、ポジション保有中や時間外に再起動すると `gLotsBseBF/SF` が `0` のままになる恐れがある（Cパターンに影響）。

---

### 2. 先読み・リペイント
- **未来データ依存**: 負のシフトや未来バー参照は見当たらない。
- **未確定足（shift=0）への依存**: `RefreshIndicators()` で `CopyBuffer(..., 0, 4, buf)` を取得し、`bfRSI[0]` / `bfBB_Up[0]` / `bfBB_Lo[0]` と現在値 `xBid` を直接比較している。バー途中で一時的に閾値を越えて約定し、確定足ではシグナルが消える（リペイント相当）挙動となり、バックテストのティックモデル次第で結果が大きく変わる可能性がある。
- **同一バー再エントリー**: `FgBarOnce` は更新されるもののエントリー条件で**一切参照されておらず（死にコード）**、同一未確定足内で決済後に再び0本になると再エントリーしうる。
- **日付境界**: `DetectSumWinTime_Func` は `TimeCurrent()` ではなく `iTime(_Symbol,_Period,0)` の日付を使うため、夏冬切替日の境界バーでわずかにズレる可能性がある。

---

### 3. ロット・証拠金
- **最小ロット（`SYMBOL_VOLUME_MIN`）**: チェック・下限クランプなし（パネル表示のみ）。`gMaxLots` や `gMaxLotDirB/S` が最小ロット未満だと発注が通らない。
- **最大ロット（`SYMBOL_VOLUME_MAX`）**: ナンピン時のみチェックあり。**1stエントリー時は `SYMBOL_VOLUME_MAX`・`gMaxLots`・`gMaxLotDirB/S` のいずれもチェックなし**。また `OnInit()` のチェック対象から `IptMaxLoti_T`（東京）が漏れており、異常値でも `Alert` のみで起動を止めない。
- **ロットステップ（`SYMBOL_VOLUME_STEP`）**: 未考慮。ナンピンは `NormalizeDouble(tLot, 2)` 固定、1stは正規化なし。ステップが `0.01` 以外の銘柄（指数・商品・暗号資産CFD等）では `TRADE_RETCODE_INVALID_VOLUME` になる。
- **証拠金不足時の挙動**: `OrderCheck()`・`OrderCalcMargin()`・余剰証拠金の事前チェックなし。証拠金不足時は `SendOrder()` が失敗して `0` を返すが、**1stの `FgEtryB/S=="Go"` もナンピンの `FgNpnB/S=="Go"` も毎tick再評価・再送信され続ける**ため、エラーログとサーバー要求の連打になる。
- **その他**: `AryMgicB/S[201][5]` に対する上限チェックが `NextAry_Fnc` / `NanpinMagInt` にないため、200回超で配列外アクセスの恐れがある。また `ModeSairyo` で `Arym==1` の分岐が抜けており `gNextAry=0` になる可能性がある。1stポジが先に消えた場合、`gLots1stB/S=0` となりDパターンで0ロット発注になりうる。

---

### 4. ブローカー依存
- **Digits / Point**: `PosiChkFnc()` とTP更新部の `tKeisuu` が `_Digits==2/3/5` しか定義されていない。**`_Digits` が 0/1/4 の銘柄**（4桁FX・指数等）では、`PosiChkFnc()` は `tKeisuu=0` で `gPrftPoint` が常に0（ポイントSL無効）、TP更新側は `tKeisuu=1` となりTP価格差が異常値になる。
- **スプレッド**: 最大スプレッドフィルターなし。買いBB判定は `bfBB_Lo[0] >= xBid` だが実際の買い約定は `xAsk` のためスプレッド分の差がある（意図的か**要確認**）。`IptSlippage=35`（ポイント単位）は実行方式により無視されるブローカーがある。
- **ストップレベル（`SYMBOL_TRADE_STOPS_LEVEL`）**: `ModifyPosTP()` の判定で `px = (ptype==POSITION_TYPE_BUY) ? xAsk : xBid;` となっており、**買い/売りの基準価格（MT5仕様は買いTP=Bid、売りTP=Ask）が逆**。さらに `MathAbs(px-tp)` なので価格がTPを追い越した状態も区別できず、`SYMBOL_TRADE_FREEZE_LEVEL` も未チェック。スキップ時に `return(true)` で抜けるため、`ogFNum==gFNum` のままTP未更新で放置されうる。
- **Filling Mode**: `trade.SetTypeFilling()` / `trade.SetTypeFillingBySymbol(_Symbol)` が未呼び出し。ブローカー・銘柄が要求するFilling Modeと `CTrade` デフォルトが合わない場合、`TRADE_RETCODE_INVALID_FILL` で発注失敗する恐れがある（MT5バージョンおよびブローカー仕様により自動適合有無は**要確認**）。
- **時刻・夏冬時間**: ライブ時は `TimeLocal()` を使用しているため、VPS/PCのタイムゾーンが日本時間以外だと稼働時間とロールオーバー前決済がすべてズレる。夏冬切替日（`03.15` / `11.05`）も `input` ではないハードコードで年ごとの実切替日と一致しない。

---

### 5. マジックナンバー重複・ポジション識別・OrderSend失敗時のエラー処理
- **マジックナンバー重複**: `OnInit()` に `MagicNumberB` と `MagicNumberS` の範囲（各200個）重複チェックなし。緊急停止のGlobalVariable名 `StopGVName` は `MagicNumberS` を含まないため、`MagicNumberB` が同じ別構成同士でボタン状態が衝突する。裁量モード時は `tMgc==0` をすべて拾うため、同銘柄の手動ポジが意図せずナンピン・一括決済対象になりうる。
- **ポジション識別**:
  - ヘッジング口座（`ACCOUNT_MARGIN_MODE_RETAIL_HEDGING`）の検証が `OnInit()` にない。
  - `gMgcMaxB/S` が `int`、`AryMgicB/S`（マジック・チケット）が `double` のため、大きな値や64bitチケットで精度落ちリスクがある（`AryMgic[m][4]` は現在未使用）。
  - `SendOrder()` は `trade.ResultOrder()` を返す。ヘッジング口座では通常ポジションチケットと一致するが、部分約定・ブローカー実装差異は**要確認**。
  - `CloseProfitRoll()` はスワップ込みだが手数料未考慮（`gPrftCrcy` はスワップ・手数料とも未考慮）。
  - `AllPosiClose*` は正常完了後も固定6回ループし、`Sleep` なしで連打する。また失敗時に `ResultRetcodeDescription()` を出力していない。
- **OrderSend失敗時のエラー処理**:
  - 3回リトライ（`Sleep(500)`）し一時的エラーのみ再試行する構成だが、失敗時のクールダウンや回数上限がなく毎tick再発注・最大1.5秒ブロックを起こし、SL決済等の遅延原因になる。
  - `TRADE_RETCODE_TIMEOUT` 後の再送は二重発注リスクがあり、事前のポジション確認がない。
  - 成功判定に `TRADE_RETCODE_DONE_PARTIAL` と `TRADE_RETCODE_PLACED` を含めており、部分約定や未約定状態でもそのまま `"Have"` 扱い・ログ出力される（実態ズレの恐れ）。
  - エラーログに銘柄・売買方向・ロット・マジック・Bid/Ask・`GetLastError()` が不足。`ModifyPosTP()` 失敗時も再試行されない。

---

### 6. 優先度順の改善提案（最大5件）
1. **【最優先】`ParameterFunc()` のリセットバグ修正と再起動時状態保護**: 関数先頭での `SwNpnMode_F` 等の東京値リセットを止め、保有ポジがある間はエントリー時間帯の設定を維持（再起動時も `gLotsBseBF/SF==0` にならないよう復元）する。
2. **【高】`_Digits` ハードコード廃止・ロット正規化・Filling Mode明示**: `tKeisuu` を `_Point` / `MathPow(10, _Digits)` に統一し、1st含む全注文で `SYMBOL_VOLUME_MIN/MAX/STEP` 正規化と `trade.SetTypeFillingBySymbol(_Symbol)`（要環境確認）を実装する。
3. **【高】失敗/証拠金不足時の連打防止と起動時検証の強化**: `OrderCheck()` 導入と失敗時クールダウン（`OnTick` 内 `Sleep` の削減・`TIMEOUT` 時二重発注防止）を行い、`OnInit()` でヘッジング口座・マジック範囲重複・`IptMaxLoti_T` を検証する。
4. **【中】`ModifyPosTP()` のBid/Ask逆転修正と再試行管理**: 買いTPは `xBid`・売りTPは `xAsk` 基準で `STOPS_LEVEL` と `FREEZE_LEVEL` を判定し、スキップ・失敗時は次ティックで再試行するフラグを持たせる。
5. **【中】未確定足依存・スプレッド・時刻依存の見直し**: 死にコードの `FgBarOnce` 活用または確定足（shift=1）化を検討し、最大スプレッド制限、金額損切りのスワップ込み化、ライブ時のサーバー時間ベース日本時間変換を導入する。
