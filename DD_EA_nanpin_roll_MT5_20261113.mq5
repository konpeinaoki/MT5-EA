//+------------------------------------------------------------------+
//| DD_EA_nanpin_roll_MT5_20261113.mq5（ロールオーバー前決済＋買売別最大ロット版）|
//| MT4版 DD_EA_nanpin_fix_20261008.mq4 からの移植                    |
//|  第1段階：設定・売買ロジック・TP/SL・裁量ロック・時間帯判定        |
//|  第2段階（未実施）：画面表示（パネル）の完全移植・ログ整備          |
//|  ※ヘッジング方式の口座が前提（マジック番号ごとにポジションを分ける）|
//|  v1.01 (2026-12-24) 時間まわり修正：ParameterFunc()で保有中の時間帯設定を|
//|    保持、ライブ時刻を日本時間(GMT+9)固定に変更                        |
//|  v1.02 (2026-12-24) ナンピン幅ADR連動（方法A）を追加：                 |
//|    実幅 = 設定幅 × (ADR ÷ 基準ADR)、スケールは上下限でクランプ        |
//|  v1.03 (2026-12-24) ADR連動ロット調整（案B：減らすだけ）を追加：        |
//|    ロット倍率 = min(1, 基準ADR÷ADR)、下限 IptADRLotScaleMin。自動のみ    |
//|  v1.04 (2026-12-24) レビュー指摘修正：CalcScaledLot の桁数をstepから算出、  |
//|    裁量時の実効ロット再代入、ADR取得失敗時は前回倍率を保持、パネル表示調整  |
//|  v1.05 (2026-12-24) ADR倍率の即時反映：日次キャッシュはADR値（gADRPt）のみ    |
//|    とし、倍率（gADRScale / gADRLotScale）は毎ティック再計算。基準ADR・上下限・  |
//|    ON/OFFを日中に変更しても反映される。ADR取得成功時にログ出力                |
//|  v1.06 (2026-12-24) 荒さ指標をATR（5分足）に置換：                          |
//|    荒さ = max(確定足ATR, 今の5分足の高安幅)。毎ティック再計算。              |
//|    荒さの下降は維持時間（IptATRHoldMin、既定15分）後に5分足ごとに段階的に戻す |
//|    上昇は即時。幅スケール下限 0.5→0.8。基準値 3000→300(Point)。            |
//|    ATRハンドルは OnInit で一度作成、OnDeinit で解放。ログは大きく変わった時だけ |
//+------------------------------------------------------------------+
#property copyright "NAOKI"
#property version   "1.06"
#include <Trade\Trade.mqh>

//--- MT4の OP_BUY / OP_SELL 相当
const int OP_BUY  = 0;
const int OP_SELL = 1;

//+------------------------------------------------------------------+
//| 列挙型（MT4版と同じ）
//+------------------------------------------------------------------+
enum emONOFFMd
{
  ModeOFF = 0, //OFF
  ModeONN = 1, //ON
};

enum emEntryMd
{
  ModeSairyo = 0, //裁量
  ModeAutoEt = 1, //自動
};

enum emBBDev
{
  ModeBBDev2 = 2, //2σ
  ModeBBDev3 = 3, //3σ
};

enum emNPN_Mag
{
  ModeNpn_A = 0, //Aパターン
  ModeNpn_B = 1, //Bパターン
  ModeNpn_C = 2, //Cパターン
  ModeNpn_D = 3, //Dパターン
};

//+------------------------------------------------------------------+
//| 入力パラメータ（MT4版の extern / input をそのまま移植）
//+------------------------------------------------------------------+
input string               SettingSairyo = "---------------------------------------";//動作モード設定---------------------------------------
input emEntryMd               SwMainMode = ModeAutoEt;  //　┣
input emONOFFMd             SwSairyoLock = ModeONN;      //　┗裁量ロック（同方向に裁量ポジがある間は自動の新規1stを停止）

input string                SettingTotLot = "-----------------------------------------------";//ナンピン最大ロット（買い売り別・0で無効）----------------------
input double             IptMaxLotAutoB = 0;           //　┣自動モード　買いナンピン1回の最大ロット(Lot)　超える分はこの値に丸める（ナンピンは止めない）
input double             IptMaxLotAutoS = 0;           //　┣自動モード　売りナンピン1回の最大ロット(Lot)
input double              IptMaxLotSaiB = 0;           //　┣裁量モード　買いナンピン1回の最大ロット(Lot)
input double              IptMaxLotSaiS = 0;           //　┗裁量モード　売りナンピン1回の最大ロット(Lot)

input string                SettingBtn = "-----------------------------------------------";//緊急停止ボタン（チャート上）----------------------
input emONOFFMd               IptBtnShow = ModeONN;       //　┣ボタンを表示する
input ENUM_BASE_CORNER       IptBtnCorner = CORNER_LEFT_UPPER; //　┣基準の角
input int                       IptBtnX = 10;             //　┣横の余白(px)
input int                       IptBtnY = 30;             //　┣縦の余白(px)
input int                       IptBtnW = 110;            //　┣ボタンの幅(px)
input int                       IptBtnH = 28;             //　┣ボタンの高さ(px)
input int                     IptBtnGap = 6;              //　┣買いと売りの間隔(px)
input int                 IptBtnFontSize = 10;            //　┣文字サイズ
input color                 IptBtnOffBg = C'36,42,54';    //　┣OFF時　背景色
input color                IptBtnOffTxt = clrWhiteSmoke;  //　┣OFF時　文字色
input color                IptBtnOffBrd = C'90,98,112';   //　┣OFF時　枠色
input color                 IptBtnOnBgB = C'150,35,35';   //　┣買いON時　背景色
input color                IptBtnOnTxtB = clrWhite;       //　┣買いON時　文字色
input color                IptBtnOnBrdB = C'226,75,74';   //　┣買いON時　枠色
input color                 IptBtnOnBgS = C'150,35,35';   //　┣売りON時　背景色
input color                IptBtnOnTxtS = clrWhite;       //　┣売りON時　文字色
input color                IptBtnOnBrdS = C'226,75,74';   //　┗売りON時　枠色

input string                 SettingSai = "-----------------------------------------------";//裁量用設定------------------------------------
input int               Ipt1PosiTPSai_B = 50;          //　┣１ポジション時テイクプロフィット（Point）　買い
input int               Ipt1PosiTPSai_S = 50;          //　┗１ポジション時テイクプロフィット（Point）　売り

input int              IptTPStep_Sai_1  = 9;           //　┣1段階○ポジまで
input int              IptTPStep_Sai_2  = 19;          //　┗2段階○ポジまで

input int              IptTotalTPSai_B1 = 15;          //　┣1段階　合計テイクプロフィット（Point）　買い
input int              IptTotalTPSai_B2 =  5;          //　┣2段階　合計テイクプロフィット（Point）　買い
input int              IptTotalTPSai_B3 =  2;          //　┗3段階　合計テイクプロフィット（Point）　買い

input int              IptTotalTPSai_S1 = 15;          //　┣1段階　合計テイクプロフィット（Point）　売り
input int              IptTotalTPSai_S2 =  5;          //　┣2段階　合計テイクプロフィット（Point）　売り
input int              IptTotalTPSai_S3 =  2;          //　┗3段階　合計テイクプロフィット（Point）　売り

input int               IptTotalSLSai_B = 0;           //　┣合計ストップロス（Point）　買い
input int               IptTotalSLSai_S = 0;           //　┣合計ストップロス（Point）　売り
input emNPN_Mag            SwNpnMode_Sai = ModeNpn_A;   //　┣ナンピンパターン
input double            IptNpnMagniBSai = 2;           //　┣マーチン倍率 Bパターン用
input double             IptNpnMagniSai = 3;           //　┗マーチン倍率 Cパターン用
input double             IptMaxLoti_Sai = 5;           //　┗最大ロット数制限(Lot)

input int             IptNpnStep_Sai_1  = 3;           //　┣1段階○ポジまで
input int             IptNpnStep_Sai_2  = 10;          //　┗2段階○ポジまで

input int             IptNpnIntvlSai_B1 = 100;         //　┣1段階　ナンピン幅（Point）　買い
input int             IptNpnIntvlSai_B2 = 200;         //　┣2段階　ナンピン幅（Point）　買い
input int             IptNpnIntvlSai_B3 = 400;         //　┗3段階　ナンピン幅（Point）　買い

input int             IptNpnIntvlSai_S1 = 100;         //　┣1段階　ナンピン幅（Point）　売り
input int             IptNpnIntvlSai_S2 = 200;         //　┣2段階　ナンピン幅（Point）　売り
input int             IptNpnIntvlSai_S3 = 400;         //　┗3段階　ナンピン幅（Point）　売り

input int              IptNpnInhTimeSai = 0;           //　┗ナンピンインターバル（分）

input int               IptNpnMaxNumSai = 30;          //　┗最大ナンピン回数
input string                  SLSetting = "---------------------------------------";//金額損切設定--------------------------------------
input double                 IptSLGakuB = 0;           //　┣損切額　買い　（口座通貨額）　0で機能停止
input double                 IptSLGakuS = 0;           //　┗損切額　売り　（口座通貨額）　0で機能停止

input string                SettingADR = "-----------------------------------------------";//ATR連動ナンピン幅（5分足ATR）------------------------------
input emONOFFMd              SwADR_Npn = ModeONN;      //　┣ATR連動ナンピン幅　ON/OFF（実幅 = 設定幅 × 荒さ÷基準ATR）
input int                   IptADRPeriod = 14;         //　┣ATR期間（5分足の本数）　確定足（shift=1）から集計
input double                IptADRBasePt = 300;        //　┣基準ATR（Point）　5分足ATRがこの値のとき設定幅どおり（パネルで確認して調整）
input double               IptADRScaleMin = 0.8;       //　┣幅スケール下限（静かな時間に幅を縮めすぎない）
input double               IptADRScaleMax = 2.0;       //　┣幅スケール上限
input int                   IptATRHoldMin = 15;        //　┣荒さの戻し待ち（分）　急変で上がった荒さは、この時間は下げない（上げは即時）
input emONOFFMd               SwADR_Lot = ModeONN;      //　┣ATR連動ロット調整　ON/OFF（倍率 = min(1, 基準ATR÷荒さ)、自動モードのみ・減らすだけ）
input double          IptADRLotScaleMin = 0.3;         //　┗ロット倍率の下限

input string                SettingAuto = "-----------------------------------------------";//自動用共通設定------------------------------------
input int                  Ipt1PosiTP_B = 50;          //　┣１ポジション時テイクプロフィット（Point）　買い
input int                  Ipt1PosiTP_S = 50;          //　┗１ポジション時テイクプロフィット（Point）　売り

input int                  IptTPStep_1  = 9;           //　┣1段階○ポジまで
input int                  IptTPStep_2  = 19;          //　┗2段階○ポジまで

input int                 IptTotalTP_B1 = 15;          //　┣1段階　合計テイクプロフィット（Point）　買い
input int                 IptTotalTP_B2 =  5;          //　┣2段階　合計テイクプロフィット（Point）　買い
input int                 IptTotalTP_B3 =  2;          //　┗3段階　合計テイクプロフィット（Point）　買い

input int                 IptTotalTP_S1 = 15;          //　┣1段階　合計テイクプロフィット（Point）　売り
input int                 IptTotalTP_S2 =  5;          //　┣2段階　合計テイクプロフィット（Point）　売り
input int                 IptTotalTP_S3 =  2;          //　┗3段階　合計テイクプロフィット（Point）　売り

input int                  IptTotalSL_B = 0;           //　┣合計ストップロス（Point）　買い
input int                  IptTotalSL_S = 0;           //　┣合計ストップロス（Point）　売り

input int                  IptNpnMaxNum = 30;          //　┣最大ナンピン回数
input int                   IptSlippage = 35;          //　┗許容スリッページ設定
input string                IptTimexxxT = "---------------------------------------";//　東京時間　------------------------------------
input emONOFFMd               SwAutoEtyT = ModeONN;     //　┣自動
input string                IptOdrSttTmA = "07:00";     //　┣開始
input string                IptOdrStpTmA = "15:00";     //　┗終了
input double                  IptLotsBT = 0.01;        //　┣買いロット
input double                  IptLotsST = 0.01;        //　┣売りロット
input emNPN_Mag              SwNpnMode_T = ModeNpn_A;   //　┣ナンピンパターン
input double              IptNpnMagniBT = 2;           //　┣マーチン倍率 Bパターン用
input double               IptNpnMagniT = 3;           //　┗マーチン倍率 Cパターン用
input double               IptMaxLoti_T = 5;           //　┗最大ロット数制限(Lot)

input int               IptNpnStep_T_1  = 3;           //　┣1段階○ポジまで
input int               IptNpnStep_T_2  = 10;          //　┗2段階○ポジまで

input int               IptNpnIntvlT_B1 = 100;         //　┣1段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlT_B2 = 200;         //　┣2段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlT_B3 = 400;         //　┗3段階　ナンピン幅（Point）　買い

input int               IptNpnIntvlT_S1 = 100;         //　┣1段階　ナンピン幅（Point）　売り
input int               IptNpnIntvlT_S2 = 200;         //　┣2段階　ナンピン幅（Point）　売り
input int               IptNpnIntvlT_S3 = 400;         //　┗3段階　ナンピン幅（Point）　売り

input int               IptNpnInhTime_T = 0;           //　┗ナンピンインターバル（分）

input emONOFFMd                  SwRSI_T = ModeONN;     //　┣RSI
input int                  IptRsiPeriodT = 14;          //　┣RSI期間
input int                     IptRSI_HiT = 75;          //　┣RSI判定値 高
input int                     IptRSI_LoT = 25;          //　┗RSI判定値 低
input emONOFFMd                   SwBB_T = ModeONN;     //　┣BB
input int                   IptBBPeriodT = 21;          //　┣BB期間
input emBBDev                  IptBBDevT = ModeBBDev2;  //　┗偏差

input string                IptTimexxxR = "---------------------------------------";//　ロンドン時間　------------------------------------
input emONOFFMd               SwAutoEtyR = ModeONN;     //　┣自動
input string                IptOdrSttTmB = "15:00";     //　┣開始
input string                IptOdrStpTmB = "21:00";     //　┗終了
input double                  IptLotsBR = 0.01;        //　┣買いロット
input double                  IptLotsSR = 0.01;        //　┣売りロット
input emNPN_Mag              SwNpnMode_R = ModeNpn_A;   //　┣ナンピンパターン
input double              IptNpnMagniBR = 2;           //　┣マーチン倍率 Bパターン用
input double               IptNpnMagniR = 3;           //　┗マーチン倍率 Cパターン用
input double               IptMaxLoti_R = 5;           //　┗最大ロット数制限(Lot)

input int               IptNpnStep_R_1  = 3;           //　┣1段階○ポジまで
input int               IptNpnStep_R_2  = 10;          //　┗2段階○ポジまで

input int               IptNpnIntvlR_B1 = 100;         //　┣1段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlR_B2 = 200;         //　┣2段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlR_B3 = 400;         //　┗3段階　ナンピン幅（Point）　買い

input int               IptNpnIntvlR_S1 = 100;         //　┣1段階　ナンピン幅（Point）　売り
input int               IptNpnIntvlR_S2 = 200;         //　┣2段階　ナンピン幅（Point）　売り
input int               IptNpnIntvlR_S3 = 400;         //　┗3段階　ナンピン幅（Point）　売り
input int               IptNpnInhTime_R = 0;           //　┗ナンピンインターバル（分）

input emONOFFMd                  SwRSI_R = ModeONN;     //　┣RSI
input int                  IptRsiPeriodR = 14;          //　┣RSI期間
input int                     IptRSI_HiR = 75;          //　┣RSI判定値 高
input int                     IptRSI_LoR = 25;          //　┗RSI判定値 低
input emONOFFMd                   SwBB_R = ModeONN;     //　┣BB
input int                   IptBBPeriodR = 21;          //　┣BB期間
input emBBDev                  IptBBDevR = ModeBBDev2;  //　┗偏差

input string                IptTimexxxN = "---------------------------------------";//　ニューヨーク時間　------------------------------------
input emONOFFMd               SwAutoEtyN = ModeONN;     //　┣自動
input string                IptOdrSttTmC = "21:00";     //　┣開始
input string                IptOdrStpTmC = "06:00";     //　┗終了
input double                  IptLotsBN = 0.01;        //　┣買いロット
input double                  IptLotsSN = 0.01;        //　┣売りロット
input emNPN_Mag              SwNpnMode_N = ModeNpn_A;   //　┣ナンピンパターン
input double              IptNpnMagniBN = 2;           //　┣マーチン倍率 Bパターン用
input double               IptNpnMagniN = 3;           //　┗マーチン倍率 Cパターン用
input double               IptMaxLoti_N = 5;           //　┗最大ロット数制限(Lot)

input int               IptNpnStep_N_1  = 3;           //　┣1段階○ポジまで
input int               IptNpnStep_N_2  = 10;          //　┗2段階○ポジまで
input int               IptNpnIntvlN_B1 = 100;         //　┣1段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlN_B2 = 200;         //　┣2段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlN_B3 = 400;         //　┗3段階　ナンピン幅（Point）　買い
input int               IptNpnIntvlN_S1 = 100;         //　┣1段階　ナンピン幅（Point）　売り
input int               IptNpnIntvlN_S2 = 200;         //　┣2段階　ナンピン幅（Point）　売り
input int               IptNpnIntvlN_S3 = 400;         //　┗3段階　ナンピン幅（Point）　売り
input int               IptNpnInhTime_N = 0;           //　┗ナンピンインターバル（分）

input emONOFFMd                  SwRSI_N = ModeONN;     //　┣RSI
input int                  IptRsiPeriodN = 14;          //　┣RSI期間
input int                     IptRSI_HiN = 75;          //　┣RSI判定値 高
input int                     IptRSI_LoN = 25;          //　┗RSI判定値 低
input emONOFFMd                   SwBB_N = ModeONN;     //　┣BB
input int                   IptBBPeriodN = 21;          //　┣BB期間
input emBBDev                  IptBBDevN = ModeBBDev2;  //　┗偏差

string                 SettingTest = "---------------------------------------";//バックテスト用 日本時間補正設定　---------------------------------
string                   IptTimeWS = "-";         //　┣月日設定（書式 MM.DD）
string                 DateSum2Win = "11.05";     //　┣夏→冬
string                 DateWin2Sum = "03.15";     //　┣冬→夏
int                 sTimeDiffSverS = 6;           //　┣夏時差 XM TITAN 6,  EXNESS 9
int                 sTimeDiffSverW = 7;           //　┗冬時差 XM TITAN 7,  EXNESS 9
input int                IptRollCloseBefore = 10;  //　ロールオーバー前の決済開始（分）※冬06:59/夏05:59（日本時間）

input string                OtherSetting = "-------------------------------------------------";//その他設定------------------------------------
string                  OrderComnt = "";          //　┣オーダーコメント
input int                   MagicNumberB = 7733000;     //　┣マジックナンバー（買い）
input int                   MagicNumberS = 7711000;     //　┗マジックナンバー（売り）　※異なる番号を設定

input string                     NoteA14 = "-------------------------";//情報、メールの設定-----------------------------------
input emONOFFMd                   ComtSW = ModeONN;     //　┗EAの作動状態表示する（OFFでバックテスト高速化）

input string                     NoteA37 = "-----------------------------------------------";//表示設定------------------------------------
input string                     NoteA38 = "";           //　┣コメントの表示位置は左上が基準
input int                         XShift = 250;          //　┣コメント群の左側余白 単位[pixel]
input int                         YShift = 90;           //　┣コメント群の上側余白 単位[pixel]
input string                    FontName = "Terminal";   //　┣フォント名は"Terminal"を推奨
input int                       FontSize = 14;           //　┣コメントの文字サイズ 単位[point]
input int                      LineSpace = 6;            //　┣コメント行間 通常4、windows表示をスケーリングしているときは15などへ。
input color                   FColor_Run = clrWhite;   //　┗コメントの表示色 通常用

string                 IndiName1 = "DD_EA";      //　変更不要
bool                         FgErr = false;      //　┣エントリー情報を表示する（OFFでバックテスト高速化）

//+------------------------------------------------------------------+
//| 内部変数
//+------------------------------------------------------------------+
#define NpnMax 200

double AryMgicB[201][5];   // [m][0]=マジック [1]=有無 [2]=ロット [3]=建値 [4]=チケット
double AryMgicS[201][5];

int gCnt_SettingUpdate=2;

string FgEtryB="";  string FgEtryS="";   // 1stエントリーのフラグ（"Go" / "Have" / "Cancel"）
string FgNpnB="";   string FgNpnS="";    // ナンピンのフラグ（"Go" / "Done"）
bool   FgSyokai=true;
bool   FgBarOnce=false;

double KjPriNpnB=0;
double KjPriNpnS=0;
double LastEtyPriceB=0;
double LastEtyPriceS=0;

double FnlLotsNpnB=0;
double FnlLotsNpnS=0;

bool FgEAClsB=false;
bool FgEAClsS=false;

int gFNumB=0; int ogFNumB=0;
int gFNumS=0; int ogFNumS=0;

bool     BarChangeM1=false; datetime BarTimeM1=0; datetime oBarTimeM1=0;
bool     BarChangeC=false;  datetime BarTimeC=0;  datetime oBarTimeC=0;

double xBid=0; double oxBid=0;
double xAsk=0; double oxAsk=0;

long gTkt1stB=0; long gTkt1stS=0;
long tTicketB=0; long tTicketS=0;

//--- ナンピン関連（ParameterFuncで設定される）
double gLotsBseBF=0; double gLotsBseSF=0;
double gLotsBseBF_Eff=0; double gLotsBseSF_Eff=0;   // 実効基準ロット（ADR倍率適用後。発注・パネル用。gLotsBseBF/SFは書き換えない）
double gNpnMagni_modeB_F=0; double gNpnMagni_modeC_F=0;
int    gNpnIntvlF_B=0; int gNpnIntvlF_S=0;
int    gNpnInhTime=0;
double gMaxLots=0;
double gMaxLotDirB=0; double gMaxLotDirS=0;   // 現在のモードの買い/売り別ナンピン最大ロット（0で無効）
bool   gStopB=false;  bool   gStopS=false;    // 緊急停止（買い／売り）
int    g1PosiTP_B=0; int g1PosiTP_S=0;
int    gTotalTP_B=0; int gTotalTP_S=0;
int    gTotalSL_B=0; int gTotalSL_S=0;
int    gNpnMaxNum=0;
bool   FgSlctT=false; bool FgSlctR=false; bool FgSlctN=false;

int    IptRsiPeriodF=14; int IptBBPeriodF=21; int IptBBDevF=2;
double IptRSI_HiF=75;    double IptRSI_LoF=25;
int    SwRSI_F=0; int SwBB_F=0; int SwNpnMode_F=0;
int    gNpnStepF_1=0; int gNpnStepF_2=0;
int    gIntvF_B1=0; int gIntvF_B2=0; int gIntvF_B3=0;
int    gIntvF_S1=0; int gIntvF_S2=0; int gIntvF_S3=0;

//--- ATR連動（5分足）。荒さ = max(確定足ATR, 今の5分足の高安幅)。倍率は毎ティック計算
int      hATR5=INVALID_HANDLE;  // iATR(_Symbol, PERIOD_M5, IptADRPeriod)。OnInitで一度だけ作成、OnDeinitで解放
double   gATRConfPt=0;          // 確定足（shift=1）のATR（Point換算）。取得失敗時は前回値を保持
bool     gATRConfOK=false;      // 確定ATRを一度でも取得できたか（未取得の間は倍率1.0）
bool     gATRNeedRefresh=true;  // 5分足が切り替わったら確定ATRを取り直す（失敗時は次のティックで再試行）
datetime gATRLastM5=0;          // 直近に見た5分足の開始時刻（切り替わり検出用）
double   gATRRawPt=0;           // 荒さの瞬時値 = max(確定ATR, 今の5分足の高安幅)（Point換算）
double   gATRHeldPt=0;          // 倍率に使う荒さ（上昇は即時、下降は維持時間経過後に5分足ごとに半分ずつ寄せる）
datetime gATRHoldUntil=0;       // この時刻までは荒さを下げない（急変で上がるたびに延長）
double   gATRScale=1.0;         // ナンピン幅のスケール（1.0=設定どおり）※CalcATRScales()で毎ティック更新
double   gATRLotScale=1.0;      // ロット倍率（1.0=通常ロット。min(1, 基準ATR÷荒さ)、下限 IptADRLotScaleMin）※同上
double   gATRLogScale=-1;       // ログ判定用：前回ログした幅スケール
double   gATRLogLot=-1;         // ログ判定用：前回ログしたロット倍率

int gNextAry=0;

//--- ポジション集計
int    NumPB=0; int NumPS=0; int NumPT=0;
int    NumSaiPB=0; int NumSaiPS=0; int NumSaiPT=0;
int    NumOtherB=0; int NumOtherS=0;   // 自分の持ち分でない同銘柄のポジション（裁量ロック用）
double gPrftPointT=0; double gPrftPointB=0; double gPrftPointS=0;
double gPrftCrcyT=0; double gPrftCrcyB=0; double gPrftCrcyS=0;
double gLotsT=0; double gLotsB=0; double gLotsS=0;
double gPrice1stB=0; double gPrice1stS=0;
double gLots1stB=0; double gLots1stS=0;
double gLotsLastB=0; double gLotsLastS=0;
int    gMgcMaxB=0; int gMgcMaxS=0;
double gAvePriceB=0; double gAvePriceS=0;
double gHiestPriceB=0; double gLoestPriceB=0;
double gHiestPriceS=0; double gLoestPriceS=0;
datetime gNpnTimeB=0; datetime gNpnTimeS=0;

//--- 稼働時間
int      gJpyYoubi=0;   // 日本時間の曜日 0=日 1=月 ... 6=土
datetime gCurTime=0;
int      GTmDiff=0;
string   FgTrdTime="StpTime";
string   FgTmZone="TKYTime";
bool     gInWin=false;
bool     gRollWin=false;
string   gSumWinTime="";

//--- インジケーター（ハンドル方式）
int    hRSI=INVALID_HANDLE;
int    hBB =INVALID_HANDLE;
int    oRsiPeriod=-1;
int    oBBPeriod=-1;
int    oBBDev=-1;
double bfRSI[4];
double bfBB_Up[4];
double bfBB_Lo[4];
int    gCopyRsiN=0;    // 【診断】RSIのCopyBufferの戻り値（4なら成功）
int    gCopyRsiErr=0;  // 【診断】RSIのCopyBufferのエラーコード
bool   gIndOK=false;   // RSI・BBの値が正しく読めたか（読めていないときは自動の新規1回目を出さない）

CTrade trade;

//--- 表示用の内部設定（MT4版の内部設定をそのまま移植）
double            DispX_P=200.0;        // 「ティックデータ待ち」の表示位置X
double            DispY_P=30.0;         // 「ティックデータ待ち」の表示位置Y
ENUM_BASE_CORNER  AltChartCorner=CORNER_LEFT_UPPER;
int               AltFixFontSize=16;
string            AltFixFontName="Arial";
string            FontNameLnA="HGP創英角ｺﾞｼﾞｯｸUB";
int               BlockShift=0;         // 60文字ごとのブロック配置ずれ調整用
int               BlockSize[]={0,1,2,3,4,5,6,360,420,480,480,540,600,660,720,780,780,840,960,1020,1080,1140,1200,1260,1320,1380,1440,1500,1560,1620,1680,1740,1800};

//+------------------------------------------------------------------+
//| インジケーターのハンドルを、期間・偏差が変わったときだけ作り直す
//+------------------------------------------------------------------+
void EnsureIndicators()
{
   if(hRSI==INVALID_HANDLE || IptRsiPeriodF!=oRsiPeriod)
   {
      if(hRSI!=INVALID_HANDLE) IndicatorRelease(hRSI);
      hRSI=iRSI(_Symbol,_Period,IptRsiPeriodF,PRICE_CLOSE);
      oRsiPeriod=IptRsiPeriodF;
   }
   if(hBB==INVALID_HANDLE || IptBBPeriodF!=oBBPeriod || (int)IptBBDevF!=oBBDev)
   {
      if(hBB!=INVALID_HANDLE) IndicatorRelease(hBB);
      hBB=iBands(_Symbol,_Period,IptBBPeriodF,0,(double)IptBBDevF,PRICE_CLOSE);
      oBBPeriod=IptBBPeriodF;
      oBBDev=(int)IptBBDevF;
   }
}

//+------------------------------------------------------------------+
//| インジケーターの値を読む（bfRSI[i] / bfBB_Up[i] / bfBB_Lo[i]、i=0が最新足）
//| MT4版の iRSI / iBands(MODE_UPPER=1, MODE_LOWER=2) に対応
//+------------------------------------------------------------------+
void RefreshIndicators()
{
   EnsureIndicators();
   double buf[];
   ArraySetAsSeries(buf,true);
   gCopyRsiN=CopyBuffer(hRSI,0,0,4,buf);
   gCopyRsiErr=(gCopyRsiN==4) ? 0 : GetLastError();
   bool okRsi=(gCopyRsiN==4);
   if(okRsi) { for(int i=0;i<4;i++) bfRSI[i]=buf[i]; }

   int nUp=CopyBuffer(hBB,1,0,4,buf);
   bool okUp=(nUp==4);
   if(okUp) { for(int i=0;i<4;i++) bfBB_Up[i]=buf[i]; }

   int nLo=CopyBuffer(hBB,2,0,4,buf);
   bool okLo=(nLo==4);
   if(okLo) { for(int i=0;i<4;i++) bfBB_Lo[i]=buf[i]; }

   gIndOK=(okRsi && okUp && okLo);

   //読めなかったときは、ハンドルを作り直す（次のティックで EnsureIndicators が作る）
   if(!gIndOK)
   {
      if(hRSI!=INVALID_HANDLE) IndicatorRelease(hRSI);
      if(hBB !=INVALID_HANDLE) IndicatorRelease(hBB);
      hRSI=INVALID_HANDLE;
      hBB =INVALID_HANDLE;
      oRsiPeriod=-1;
      oBBPeriod=-1;
      oBBDev=-1;
   }
}

//+------------------------------------------------------------------+
//| Expert initialization function
//+------------------------------------------------------------------+
int OnInit()
{
   Comment("");
   FgSyokai=true;

   EventSetMillisecondTimer(2200);
   DrawAltTextA(IndiName1+"_ALCU","PF",TimeToString(iTime(_Symbol,_Period,0)),"ティックデータ待ち",DispX_P,DispY_P,clrAqua,AltFixFontSize,AltFixFontName);

   //マジック番号の割り当て（MT4版と同じ：基準番号＋連番）
   for(int m=1;m<=NpnMax;m++)
   {
      AryMgicB[m][0]=MagicNumberB+m;
      AryMgicS[m][0]=MagicNumberS+m;
   }

   oBarTimeM1=0;
   gCnt_SettingUpdate=3;

   trade.SetAsyncMode(false);
   trade.SetDeviationInPoints(IptSlippage);

   EnsureIndicators();

   //5分足ATRのハンドル（一度だけ作成。期間を変えるとEAは再初期化されるので、そのとき作り直される）
   hATR5=iATR(_Symbol,PERIOD_M5,IptADRPeriod);
   if(hATR5==INVALID_HANDLE) Print("[ATR] iATR ハンドル作成失敗 err=",GetLastError());

   //緊急停止の状態を読み込み、ボタンを作る
   if(!MQLInfoInteger(MQL_TESTER))
   {
      gStopB=(GlobalVariableCheck(StopGVName("B")) && GlobalVariableGet(StopGVName("B"))>0.5);
      gStopS=(GlobalVariableCheck(StopGVName("S")) && GlobalVariableGet(StopGVName("S"))>0.5);
   }
   CreateStopButtons();

   if(IptMaxLoti_Sai<=0 || IptMaxLoti_R<=0 || IptMaxLoti_N<=0)
   {
      Alert("The maximum lot size is incorrect.");
   }

   Print("★★★★★　OnInit()  ",MQLInfoString(MQL_PROGRAM_NAME));
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   if(hRSI!=INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hBB !=INVALID_HANDLE) IndicatorRelease(hBB);
   if(hATR5!=INVALID_HANDLE) IndicatorRelease(hATR5);
   hATR5=INVALID_HANDLE;
   DelObjBseName_Func(IndiName1);
   DelObjBseName_Func("TXT-");
   Comment("");
}

//+------------------------------------------------------------------+
//| 緊急停止ボタン
//+------------------------------------------------------------------+
string StopGVName(string side)
{
   return("NPN_STOP_"+side+"_"+_Symbol+"_"+IntegerToString(MagicNumberB)+"_"+IntegerToString((int)SwMainMode));
}

string StopBtnName(string side){ return(IndiName1+"_BTN_"+side); }

void DrawOneStopButton(string side,int xOff)
{
   string nm=StopBtnName(side);
   bool on=(side=="B") ? gStopB : gStopS;
   if(ObjectFind(0,nm)<0) ObjectCreate(0,nm,OBJ_BUTTON,0,0,0);

   color bg =IptBtnOffBg, tx=IptBtnOffTxt, br=IptBtnOffBrd;
   if(on && side=="B"){ bg=IptBtnOnBgB; tx=IptBtnOnTxtB; br=IptBtnOnBrdB; }
   if(on && side=="S"){ bg=IptBtnOnBgS; tx=IptBtnOnTxtS; br=IptBtnOnBrdS; }

   string label=(side=="B") ? "買い停止 " : "売り停止 ";
   label+=(on ? "ON" : "OFF");

   ObjectSetInteger(0,nm,OBJPROP_CORNER,IptBtnCorner);
   ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,xOff);
   ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,IptBtnY);
   ObjectSetInteger(0,nm,OBJPROP_XSIZE,IptBtnW);
   ObjectSetInteger(0,nm,OBJPROP_YSIZE,IptBtnH);
   ObjectSetInteger(0,nm,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,nm,OBJPROP_COLOR,tx);
   ObjectSetInteger(0,nm,OBJPROP_BORDER_COLOR,br);
   ObjectSetInteger(0,nm,OBJPROP_FONTSIZE,IptBtnFontSize);
   ObjectSetString(0,nm,OBJPROP_TEXT,label);
   ObjectSetInteger(0,nm,OBJPROP_STATE,false);
   ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,nm,OBJPROP_ZORDER,10);
}

void CreateStopButtons()
{
   if(IptBtnShow!=ModeONN){ ObjectDelete(0,StopBtnName("B")); ObjectDelete(0,StopBtnName("S")); return; }

   //左の角：買いが基準側、右の角：売りが角側（見た目は常に 買い→売り の順）
   bool rightSide=(IptBtnCorner==CORNER_RIGHT_UPPER || IptBtnCorner==CORNER_RIGHT_LOWER);
   int x1=IptBtnX;
   int x2=IptBtnX+IptBtnW+IptBtnGap;
   if(rightSide){ DrawOneStopButton("S",x1); DrawOneStopButton("B",x2); }
   else         { DrawOneStopButton("B",x1); DrawOneStopButton("S",x2); }
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| チャートのクリック（緊急停止ボタンの切り替え）
//+------------------------------------------------------------------+
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
{
   if(id!=CHARTEVENT_OBJECT_CLICK) return;

   string side="";
   if(sparam==StopBtnName("B")) side="B";
   if(sparam==StopBtnName("S")) side="S";
   if(side=="") return;

   if(side=="B") gStopB=!gStopB;
   else          gStopS=!gStopS;

   bool on=(side=="B") ? gStopB : gStopS;
   if(!MQLInfoInteger(MQL_TESTER)) GlobalVariableSet(StopGVName(side),on ? 1.0 : 0.0);
   Print("★★★ 緊急停止 ",(side=="B" ? "買い" : "売り")," = ",(on ? "ON" : "OFF"));

   CreateStopButtons();
   if(ComtSW==ModeONN) ComtDrawFinal();
}

//+------------------------------------------------------------------+
//| Timer（表示の更新用）
//+------------------------------------------------------------------+
void OnTimer()
{
   if(ComtSW==ModeONN)
   {
      ComtDrawFinal();
      ChartRedraw(0);
   }
}

//+------------------------------------------------------------------+
//| OnTick（売買の中心：MT4版のOnTickと同じ順番で処理する）
//+------------------------------------------------------------------+
void OnTick()
{
   //計算タイミング
   BarTimeM1=iTime(_Symbol,PERIOD_M1,0);
   BarChangeM1=(oBarTimeM1!=BarTimeM1);
   oBarTimeM1=BarTimeM1;

   BarTimeC=iTime(_Symbol,_Period,0);
   BarChangeC=(oBarTimeC!=BarTimeC);
   oBarTimeC=BarTimeC;

   //裁量検出用
   FgEAClsB=false;
   FgEAClsS=false;

   //時間計算（日本時間）
   DetectSumWinTime_Func(TimeToString(iTime(_Symbol,_Period,0),TIME_DATE));
   TradeTimeFunc();

   xBid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   xAsk=SymbolInfoDouble(_Symbol,SYMBOL_ASK);

   if(FgSyokai)
   {
      oxBid=xBid;
      oxAsk=xAsk;
      DelObjBseName_Func(IndiName1+"_ALCU");   // 初回ティックで「ティックデータ待ち」を消す
   }

   if(BarChangeC || FgSyokai)
   {
      FgBarOnce=true;
   }

   //パラメーター選択
   ParameterFunc();
   //ポジションチェック（移動禁止）
   PosiChkFnc();

   //裁量初期ポジション記憶
   if(SwMainMode==ModeSairyo)
   {
      if(NumSaiPB>0) gLotsBseBF=AryMgicB[0][2];
      if(NumSaiPS>0) gLotsBseSF=AryMgicS[0][2];
      //基準ロットを上書きした直後に実効ロットを再代入（ParameterFunc()の古い値を使わない）
      gLotsBseBF_Eff=gLotsBseBF;
      gLotsBseSF_Eff=gLotsBseSF;
   }

   //動作フラグ（即時稼働のため常にtrue）
   bool FgTmg=true;

   if(NumPB==0 && NumSaiPB==0)
   {
      for(int m=0;m<=NpnMax;m++)
      {
         AryMgicB[m][1]=0;
         AryMgicB[m][2]=0;
         AryMgicB[m][3]=0;
         AryMgicB[m][4]=0;
      }
   }

   if(NumPS==0 && NumSaiPS==0)
   {
      for(int m=0;m<=NpnMax;m++)
      {
         AryMgicS[m][1]=0;
         AryMgicS[m][2]=0;
         AryMgicS[m][3]=0;
         AryMgicS[m][4]=0;
      }
   }

   //インジケーター値の更新
   RefreshIndicators();

   //--- 1stエントリーの判定（自動モードのみ）
   if(FgTmg && gIndOK && SwMainMode==ModeAutoEt && FgTrdTime=="ActTime")
   {
      if(SwRSI_F==ModeONN && SwBB_F==ModeOFF)
      {
         if( NumPB==0 && bfRSI[1]>IptRSI_LoF && bfRSI[0]<=IptRSI_LoF )
         {
            FgEtryB="Go"; FgBarOnce=false; KjPriNpnB=0;
         }
         if( NumPS==0 && bfRSI[1]<IptRSI_HiF && bfRSI[0]>=IptRSI_HiF )
         {
            FgEtryS="Go"; FgBarOnce=false; KjPriNpnS=0;
         }
      }
      else if(SwRSI_F==ModeOFF && SwBB_F==ModeONN)
      {
         if( NumPB==0 && bfBB_Lo[1]<iLow(_Symbol,_Period,1) && bfBB_Lo[0]>=xBid )
         {
            FgEtryB="Go"; FgBarOnce=false; KjPriNpnB=0;
         }
         if( NumPS==0 && bfBB_Up[1]>iHigh(_Symbol,_Period,1) && bfBB_Up[0]<=xBid )
         {
            FgEtryS="Go"; FgBarOnce=false; KjPriNpnS=0;
         }
      }
      else if(SwRSI_F==ModeONN && SwBB_F==ModeONN)
      {
         if(   NumPB==0 &&
             ( bfBB_Lo[1]<iLow(_Symbol,_Period,1) || bfRSI[1]>IptRSI_LoF ) &&
             ( bfBB_Lo[0]>=xBid && bfRSI[0]<=IptRSI_LoF )
           )
         {
            FgEtryB="Go"; FgBarOnce=false; KjPriNpnB=0;
         }
         if(   NumPS==0 &&
             ( bfBB_Up[1]>iHigh(_Symbol,_Period,1) || bfRSI[1]<IptRSI_HiF ) &&
             ( bfBB_Up[0]<=xBid && bfRSI[0]>=IptRSI_HiF )
           )
         {
            FgEtryS="Go"; FgBarOnce=false; KjPriNpnS=0;
         }
      }
   }

   //裁量ロック：同方向に裁量(=自動EAの持ち分でない)ポジがある間は、自動の新規1stを停止する
   //            買いは買い／売りは売りの方向別。ナンピン追加には影響させない。
   if(SwSairyoLock==ModeONN && SwMainMode==ModeAutoEt)
   {
      if(NumOtherB>0 && FgEtryB=="Go") FgEtryB="";
      if(NumOtherS>0 && FgEtryS=="Go") FgEtryS="";
   }

   //【診断】新しい足の最初のティックで、新規が入らない理由を1行ログに出す
   if(BarChangeC && SwMainMode==ModeAutoEt)
   {
      Print("[診断] ",TimeToString(gCurTime,TIME_DATE|TIME_SECONDS),
            " 時間帯=",FgTmZone," 稼働=",FgTrdTime,
            " RSI取得=",gCopyRsiN,"(err=",gCopyRsiErr,") 指標OK=",gIndOK,
            " RSI[1]=",DoubleToString(bfRSI[1],2)," RSI[0]=",DoubleToString(bfRSI[0],2),
            " 売買RSI基準=",DoubleToString(IptRSI_LoF,0),"/",DoubleToString(IptRSI_HiF,0),
            " BB下[1]=",DoubleToString(bfBB_Lo[1],2)," 安値[1]=",DoubleToString(iLow(_Symbol,_Period,1),2),
            " BB上[1]=",DoubleToString(bfBB_Up[1],2)," 高値[1]=",DoubleToString(iHigh(_Symbol,_Period,1),2),
            " 自買=",NumPB," 自売=",NumPS," 他買=",NumOtherB," 他売=",NumOtherS,
            " 1st買=",FgEtryB," 1st売=",FgEtryS);
   }

   //ナンピンフラグ生成（毎tickリセットして現在の条件だけで判定する）
   datetime KjTimeB=0;
   datetime KjTimeS=0;
   FgNpnB="";
   FgNpnS="";

   if( (FgTmg||FgSyokai) && 0<gFNumB && gFNumB<gNpnMaxNum && gNpnMaxNum!=0 )
   {
      KjPriNpnB=LastEtyPriceB-gPt2K(gNpnIntvlF_B);
      KjTimeB=gNpnTimeB+gNpnInhTime*60;
      if( xAsk<KjPriNpnB && KjTimeB<TimeCurrent() ) FgNpnB="Go";
   }
   if( (FgTmg||FgSyokai) && 0<gFNumS && gFNumS<gNpnMaxNum && gNpnMaxNum!=0 )
   {
      KjPriNpnS=LastEtyPriceS+gPt2K(gNpnIntvlF_S);
      KjTimeS=gNpnTimeS+gNpnInhTime*60;
      if( KjPriNpnS<xBid && KjTimeS<TimeCurrent() ) FgNpnS="Go";
   }

   //稼働時間外は、1stの新規を取り消す
   if(FgTrdTime=="StpTime")
   {
      if(FgEtryB=="Go") FgEtryB="Cancel";
      if(FgEtryS=="Go") FgEtryS="Cancel";
   }

   //ロールオーバー前は、新規・ナンピンを止めて、利益のポジションを決済する
   if(gRollWin)
   {
      if(FgEtryB=="Go") FgEtryB="Cancel";
      if(FgEtryS=="Go") FgEtryS="Cancel";
      FgNpnB="";
      FgNpnS="";
      CloseProfitRoll();
   }

   //緊急停止：その方向の新規・ナンピンを止める（既存ポジション・TP・決済は通常どおり）
   if(gStopB){ if(FgEtryB=="Go") FgEtryB="Cancel"; FgNpnB=""; }
   if(gStopS){ if(FgEtryS=="Go") FgEtryS="Cancel"; FgNpnS=""; }

   //--- Buy 1st
   if(FgEtryB=="Go")
   {
      tTicketB=SendOrder(OP_BUY,gLotsBseBF_Eff,(long)AryMgicB[1][0]);
      if(0<tTicketB)
      {
         gTkt1stB=tTicketB;
         FgEtryB="Have";
         if(FgErr) DrawTxt("ET","<  Buy 1st　Lot "+dts2(gLotsBseBF_Eff),clrWhite,20);
         Print("★★★ HaveBuy 1st Ticket=",tTicketB,"  PosiNum=",NumPB);
      }
      else
      {
         Print("★★★ ERROR Buy 1st Entry");
      }
   }

   //--- Buy ナンピン
   if(FgNpnB=="Go")
   {
      double tLot=0;
      if(SwNpnMode_F==ModeNpn_A)
      {
         double tAddLot=0;
         if(gLots1stB>=1.0) tAddLot=1.0;
         if(gLots1stB< 1.0) tAddLot=0.1;
         if(gLots1stB< 0.1) tAddLot=0.01;
         tLot=gLotsLastB+tAddLot;
         NextAry_Fnc("BUY",(int)gMgcMaxB);
      }
      if(SwNpnMode_F==ModeNpn_B){ tLot=gLotsLastB*gNpnMagni_modeB_F; NextAry_Fnc("BUY",(int)gMgcMaxB); }
      if(SwNpnMode_F==ModeNpn_C){ tLot=gLotsBseBF_Eff*NanpinMagInt("BUY",(int)gMgcMaxB,gNpnMagni_modeC_F); }
      if(SwNpnMode_F==ModeNpn_D){ tLot=gLots1stB; NextAry_Fnc("BUY",(int)gMgcMaxB); }

      double tMaxLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
      if(tMaxLot<tLot) tLot=tMaxLot;
      if(gMaxLots<tLot) tLot=gMaxLots;

      //買い別の最大ロット：超える場合はその値に丸める（ナンピンは止めない）
      if(gMaxLotDirB>0 && gMaxLotDirB<tLot) tLot=gMaxLotDirB;

      FnlLotsNpnB=NormalizeDouble(tLot,2);

      tTicketB=SendOrder(OP_BUY,FnlLotsNpnB,(long)AryMgicB[gNextAry][0]);
      if(0<tTicketB)
      {
         FgNpnB="Done";
         if(FgErr) DrawTxt("NPB"+dts1(NumPB+NumSaiPB+1),"<  Buy  Lot "+dts2(FnlLotsNpnB),clrWhite,20);
         Print("★★★ HaveBuy Npn Ticket=",tTicketB,"  PosiNum=",NumPB+NumSaiPB+1);
      }
      else
      {
         Print("★★★ ERROR Buy Nanpin Entry");
      }
   }

   //--- Sell 1st
   if(FgEtryS=="Go")
   {
      tTicketS=SendOrder(OP_SELL,gLotsBseSF_Eff,(long)AryMgicS[1][0]);
      if(0<tTicketS)
      {
         gTkt1stS=tTicketS;
         FgEtryS="Have";
         if(FgErr) DrawTxt("ET","<  Sell 1st Lot "+dts2(gLotsBseSF_Eff),clrWhite,20);
         Print("★★★ HaveSell 1st Ticket=",tTicketS,"  PosiNum=",NumPS);
      }
      else
      {
         Print("★★★ ERROR Sell 1st Entry");
      }
   }

   //--- Sell ナンピン
   if(FgNpnS=="Go")
   {
      double tLot=0;
      if(SwNpnMode_F==ModeNpn_A)
      {
         double tAddLot=0;
         if(gLots1stS>=1.0) tAddLot=1.0;
         if(gLots1stS< 1.0) tAddLot=0.1;
         if(gLots1stS< 0.1) tAddLot=0.01;
         tLot=gLotsLastS+tAddLot;
         NextAry_Fnc("SELL",(int)gMgcMaxS);
      }
      if(SwNpnMode_F==ModeNpn_B){ tLot=gLotsLastS*gNpnMagni_modeB_F; NextAry_Fnc("SELL",(int)gMgcMaxS); }
      if(SwNpnMode_F==ModeNpn_C){ tLot=gLotsBseSF_Eff*NanpinMagInt("SELL",(int)gMgcMaxS,gNpnMagni_modeC_F); }
      if(SwNpnMode_F==ModeNpn_D){ tLot=gLots1stS; NextAry_Fnc("SELL",(int)gMgcMaxS); }

      double tMaxLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
      if(tMaxLot<tLot) tLot=tMaxLot;
      if(gMaxLots<tLot) tLot=gMaxLots;
      //売り別の最大ロット：超える場合はその値に丸める（ナンピンは止めない）
      if(gMaxLotDirS>0 && gMaxLotDirS<tLot) tLot=gMaxLotDirS;

      FnlLotsNpnS=NormalizeDouble(tLot,2);

      tTicketS=SendOrder(OP_SELL,FnlLotsNpnS,(long)AryMgicS[gNextAry][0]);
      if(0<tTicketS)
      {
         FgNpnS="Done";
         if(FgErr) DrawTxt("NPS"+dts1(NumPS+NumSaiPS+1),"<  Sell  Lot "+dts2(FnlLotsNpnS),clrWhite,20);
         Print("★★★ HaveSell Npn Ticket=",tTicketS,"  PosiNum=",NumPS+NumSaiPS+1);
      }
      else
      {
         Print("★★★ ERROR Sell Nanpin Entry");
      }
   }

   if(FgTmg)
   {
      //指値決済（TP）の更新 ------------------------------------------
      if( (ogFNumB!=gFNumB && gFNumB>0) || (gCnt_SettingUpdate>0 && gFNumB>0) )
      {
         double tKeisuu=1;
         if(_Digits==2){tKeisuu=100;}
         if(_Digits==3){tKeisuu=1000;}
         if(_Digits==5){tKeisuu=100000;}
         double tTPPoint=0;
         if(1==gFNumB) tTPPoint=g1PosiTP_B;
         if(2<=gFNumB) tTPPoint=gTotalTP_B;
         double tTPPriceDiff=(tTPPoint/tKeisuu)/gFNumB;
         TP_update_Fnc(gAvePriceB+tTPPriceDiff,"B");
      }
      if( (ogFNumS!=gFNumS && gFNumS>0) || (gCnt_SettingUpdate>0 && gFNumS>0) )
      {
         double tKeisuu=1;
         if(_Digits==2){tKeisuu=100;}
         if(_Digits==3){tKeisuu=1000;}
         if(_Digits==5){tKeisuu=100000;}
         double tTPPoint=0;
         if(1==gFNumS) tTPPoint=g1PosiTP_S;
         if(2<=gFNumS) tTPPoint=gTotalTP_S;
         double tTPPriceDiff=(tTPPoint/tKeisuu)/gFNumS;
         TP_update_Fnc(gAvePriceS-tTPPriceDiff,"S");
      }
      if(gCnt_SettingUpdate>0) gCnt_SettingUpdate--;

      //合計損切り（ポイント建て・2ポジ以上）
      if(2<=gFNumB)
      {
         if(gTotalSL_B!=0 && gPrftPointB<=gTotalSL_B)
         {
            if(FgErr) DrawTxt("SL","<  Buy SL "+dts1(gPrftPointB),clrRed,35);
            AllPosiCloseBuy_func();
            FgEAClsB=true;
         }
      }
      if(2<=gFNumS)
      {
         if(gTotalSL_S!=0 && gPrftPointS<=gTotalSL_S)
         {
            if(FgErr) DrawTxt("SL","<  Sell SL "+dts1(gPrftPointS),clrRed,35);
            AllPosiCloseSell_func();
            FgEAClsS=true;
         }
      }
   }

   //金額損切り
   if(1<=gFNumB)
   {
      if(IptSLGakuB!=0 && gPrftCrcyB<(-MathAbs(IptSLGakuB)))
      {
         if(FgErr) DrawTxt("SL","<  Buy LossCut "+dts1(gPrftCrcyB),clrRed,35);
         AllPosiCloseBuy_func();
         FgEAClsB=true;
      }
   }
   if(1<=gFNumS)
   {
      if(IptSLGakuS!=0 && gPrftCrcyS<(-MathAbs(IptSLGakuS)))
      {
         if(FgErr) DrawTxt("SL","<  Sell LossCut "+dts1(gPrftCrcyS),clrRed,35);
         AllPosiCloseSell_func();
         FgEAClsS=true;
      }
   }

   //表示はOnTimer（2.2秒ごと）で更新する（毎ティックに描き直すと重くなるため）

   ogFNumB=gFNumB;
   ogFNumS=gFNumS;
   if(FgSyokai) FgSyokai=false;
   oxBid=xBid;
   oxAsk=xAsk;
}

//+------------------------------------------------------------------+
//| このEAの持ち分のマジック番号か（MT4版の FgFindMgc と同じ判定）
//+------------------------------------------------------------------+
bool IsOwnMagic(long tMgc, int &AryNo, bool &isBuyArr)
{
   AryNo=0;
   isBuyArr=false;
   for(int m=1;m<=NpnMax;m++)
   {
      if(tMgc==(long)AryMgicB[m][0]){ AryNo=m; isBuyArr=true;  return(true); }
      if(tMgc==(long)AryMgicS[m][0]){ AryNo=m; isBuyArr=false; return(true); }
      if(SwMainMode==ModeSairyo && tMgc==0){ AryNo=0; return(true); }
   }
   return(false);
}

bool IsOwnMagicSimple(long tMgc)
{
   int AryNo; bool dummy;
   return IsOwnMagic(tMgc,AryNo,dummy);
}

//+------------------------------------------------------------------+
//| ポジションの集計（MT4版 PosiChkFnc の移植）
//+------------------------------------------------------------------+
void PosiChkFnc()
{
   NumPT=0;      NumPB=0;      NumPS=0;
   NumSaiPT=0;   NumSaiPB=0;   NumSaiPS=0;
   NumOtherB=0;  NumOtherS=0;
   gPrftPointT=0; gPrftPointB=0; gPrftPointS=0;
   gPrftCrcyT=0;  gPrftCrcyB=0;  gPrftCrcyS=0;
   gLotsT=0;      gLotsB=0;      gLotsS=0;

   gTkt1stB=0;   gTkt1stS=0;
   gPrice1stB=0; gPrice1stS=0;

   gMgcMaxB=-999;
   gMgcMaxS=-999;

   gLotsLastB=0;
   gLotsLastS=0;

   gAvePriceB=0;
   double NumLB=0;
   double NumPriceXLotB=0;
   gHiestPriceB=0;
   gLoestPriceB=999999999;

   gAvePriceS=0;
   double NumLS=0;
   double NumPriceXLotS=0;
   gHiestPriceS=0;
   gLoestPriceS=999999999;

   gNpnTimeB=0;
   gNpnTimeS=0;

   datetime tLatestOpenB=0;
   datetime tLatestOpenS=0;

   for(int a=0; a<PositionsTotal(); a++)
   {
      ulong tk=PositionGetTicket(a);
      if(tk==0 || !PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;

      long tMgc=PositionGetInteger(POSITION_MAGIC);
      long tType=PositionGetInteger(POSITION_TYPE);
      datetime tOpenTm=(datetime)PositionGetInteger(POSITION_TIME);
      double tLot=PositionGetDouble(POSITION_VOLUME);
      double tOpenPrice=PositionGetDouble(POSITION_PRICE_OPEN);
      double tProfit=PositionGetDouble(POSITION_PROFIT);

      //MT4版の OrderClosePrice() に相当する値（未決済は現在値で計算）
      double tCurPrice=(tType==POSITION_TYPE_BUY) ? xBid : xAsk;

      int AryNo=0; bool isBuyArr=false;
      if(!IsOwnMagic(tMgc,AryNo,isBuyArr))
      {
         //自分の持ち分でない同銘柄のポジション（裁量ロック用：方向別に数える）
         if(tType==POSITION_TYPE_BUY)  NumOtherB++;
         if(tType==POSITION_TYPE_SELL) NumOtherS++;
         continue;
      }

      if(tType==POSITION_TYPE_BUY)
      {
         //建玉時間が最新のポジションのロット・時間を採用する
         if(tOpenTm>=tLatestOpenB)
         {
            tLatestOpenB=tOpenTm;
            gLotsLastB=tLot;
            gNpnTimeB=tOpenTm;
         }
         if(gMgcMaxB<tMgc) gMgcMaxB=(int)tMgc;
         if(tMgc!=0) NumPB++;
         if(tMgc==0) NumSaiPB++;
         gPrftPointB+=tCurPrice-tOpenPrice;
         gPrftCrcyB +=tProfit;
         gLotsB     +=tLot;
         AryMgicB[AryNo][1]=55;
         AryMgicB[AryNo][2]=tLot;
         AryMgicB[AryNo][3]=tOpenPrice;
         AryMgicB[AryNo][4]=(double)PositionGetInteger(POSITION_TICKET);
         if(gHiestPriceB<tOpenPrice) gHiestPriceB=tOpenPrice;
         if(gLoestPriceB>tOpenPrice) gLoestPriceB=tOpenPrice;
         NumLB+=tLot;
         NumPriceXLotB+=tOpenPrice*tLot;
      }
      if(tType==POSITION_TYPE_SELL)
      {
         if(tOpenTm>=tLatestOpenS)
         {
            tLatestOpenS=tOpenTm;
            gLotsLastS=tLot;
            gNpnTimeS=tOpenTm;
         }
         if(gMgcMaxS<tMgc) gMgcMaxS=(int)tMgc;
         if(tMgc!=0) NumPS++;
         if(tMgc==0) NumSaiPS++;
         gPrftPointS+=tOpenPrice-tCurPrice;
         gPrftCrcyS +=tProfit;
         gLotsS     +=tLot;
         AryMgicS[AryNo][1]=55;
         AryMgicS[AryNo][2]=tLot;
         AryMgicS[AryNo][3]=tOpenPrice;
         AryMgicS[AryNo][4]=(double)PositionGetInteger(POSITION_TICKET);
         if(gHiestPriceS<tOpenPrice) gHiestPriceS=tOpenPrice;
         if(gLoestPriceS>tOpenPrice) gLoestPriceS=tOpenPrice;
         NumLS+=tLot;
         NumPriceXLotS+=tOpenPrice*tLot;
      }
   }

   if(SwMainMode==ModeSairyo)
   {
      gPrice1stB=AryMgicB[0][3];
      gPrice1stS=AryMgicS[0][3];
      gLots1stB=AryMgicB[0][2];
      gLots1stS=AryMgicS[0][2];
   }
   else
   {
      gPrice1stB=AryMgicB[1][3];
      gPrice1stS=AryMgicS[1][3];
      gLots1stB=AryMgicB[1][2];
      gLots1stS=AryMgicS[1][2];
   }

   double tKeisuu=0;
   if(_Digits==2){tKeisuu=100;}
   if(_Digits==3){tKeisuu=1000;}
   if(_Digits==5){tKeisuu=100000;}

   gPrftPointB=gPrftPointB*tKeisuu;
   gPrftPointS=gPrftPointS*tKeisuu;
   gPrftPointT=gPrftPointB+gPrftPointS;

   NumPT=NumPB+NumPS;
   NumSaiPT=NumSaiPB+NumSaiPS;
   gLotsT=gLotsB+gLotsS;
   gPrftCrcyT=gPrftCrcyB+gPrftCrcyS;

   gFNumB=NumPB;
   if(SwMainMode==ModeSairyo) gFNumB=gFNumB+NumSaiPB;
   gFNumS=NumPS;
   if(SwMainMode==ModeSairyo) gFNumS=gFNumS+NumSaiPS;

   LastEtyPriceB=gLoestPriceB;
   LastEtyPriceS=gHiestPriceS;

   if(NumLB!=0) gAvePriceB=NumPriceXLotB/NumLB;
   if(NumLS!=0) gAvePriceS=NumPriceXLotS/NumLS;
}

//+------------------------------------------------------------------+
//| 確定足（shift=1）の5分足ATRを取り直す（Point換算で gATRConfPt に保存）
//| 取得失敗時は false を返し、gATRConfPt は前回値のまま
//+------------------------------------------------------------------+
bool FetchATRConfirmed()
{
   if(hATR5==INVALID_HANDLE || _Point<=0) return(false);

   double buf[];
   ArraySetAsSeries(buf,true);
   if(CopyBuffer(hATR5,0,1,1,buf)!=1) return(false);
   //異常値ガード：EMPTY_VALUE／NaN／Inf、または0以下は取得失敗（前回値を保持）
   if(buf[0]==EMPTY_VALUE || !MathIsValidNumber(buf[0])) return(false);
   if(buf[0]<=0) return(false);

   gATRConfPt=buf[0]/_Point;
   gATRConfOK=true;
   return(true);
}

//+------------------------------------------------------------------+
//| 荒さを更新する（毎ティック）
//|   瞬時値 gATRRawPt = max(確定足ATR, 今の5分足の高安幅)  ※二重計上しないため max
//|   倍率に使う gATRHeldPt：
//|     上昇（瞬時値が保持値を超えた）→ 即時に追従し、維持時間を取り直す
//|     下降 → 維持時間が過ぎ、かつ5分足が切り替わったときだけ、差の半分ずつ寄せる（段階的）
//| 倍率は保持値から CalcATRScales() で計算する（幅は荒さに比例、ロットは荒さに反比例）
//+------------------------------------------------------------------+
void UpdateATRRoughness()
{
   //5分足の切り替わりを検出し、確定ATRを取り直す
   datetime m5=iTime(_Symbol,PERIOD_M5,0);
   bool newM5=(m5!=gATRLastM5);
   gATRLastM5=m5;
   if(newM5) gATRNeedRefresh=true;
   if(gATRNeedRefresh || !gATRConfOK)
   {
      if(FetchATRConfirmed()) gATRNeedRefresh=false;   // 失敗時は前回値を保持（次のティックで再試行）
   }

   //今動いている5分足（shift=0）の高安幅：毎ティック取得
   double curPt=0;
   double hi=iHigh(_Symbol,PERIOD_M5,0);
   double lo=iLow(_Symbol,PERIOD_M5,0);
   if(hi>0 && lo>0 && hi>=lo && _Point>0) curPt=(hi-lo)/_Point;

   //起動直後（確定ATRが未取得）は倍率1.0のまま
   if(!gATRConfOK)
   {
      gATRRawPt=0;
      gATRHeldPt=0;
      gATRHoldUntil=0;
      return;
   }

   gATRRawPt=MathMax(gATRConfPt,curPt);

   if(gATRHeldPt<=0)
   {
      //初回の取得：維持は不要
      gATRHeldPt=gATRRawPt;
      gATRHoldUntil=0;
   }
   else if(gATRRawPt>=gATRHeldPt)
   {
      //急変による上昇：即時反映し、維持時間を取り直す
      if(gATRRawPt>gATRHeldPt) gATRHoldUntil=TimeCurrent()+IptATRHoldMin*60;
      gATRHeldPt=gATRRawPt;
   }
   else if(TimeCurrent()>=gATRHoldUntil && newM5)
   {
      //下降：維持時間経過後、5分足の切り替わりごとに差の半分ずつ戻す
      gATRHeldPt=gATRRawPt+(gATRHeldPt-gATRRawPt)*0.5;
   }
}

//+------------------------------------------------------------------+
//| ATR連動の倍率を計算する（毎ティック呼ぶ。保持荒さ gATRHeldPt と現在の入力値から算出）
//| 荒さ未取得・基準ATR<=0 のときは 1.0（設定どおり）
//| SwADR_Npn / SwADR_Lot は独立に判定する（ナンピン幅・ロットそれぞれON時のみ倍率を適用）
//+------------------------------------------------------------------+
void CalcATRScales()
{
   gATRScale=1.0;
   gATRLotScale=1.0;
   double R=gATRHeldPt;
   if(R>0 && IptADRBasePt>0)
   {
      //ナンピン幅スケール（SwADR_Npn＝ON のときだけ）：荒さ÷基準、下限・上限でクランプ
      if(SwADR_Npn==ModeONN)
         gATRScale=MathMin(IptADRScaleMax,MathMax(IptADRScaleMin,R/IptADRBasePt));
      //ロット倍率（SwADR_Lot＝ON のときだけ）：min(1.0, 基準÷荒さ)、下限でクランプ
      if(SwADR_Lot==ModeONN)
         gATRLotScale=MathMin(1.0,MathMax(IptADRLotScaleMin,IptADRBasePt/R));
   }

   //ログは倍率が大きく変わったとき（0.1以上）だけ出す。毎ティックは出さない
   if(R>0 && (MathAbs(gATRScale-gATRLogScale)>=0.1 || MathAbs(gATRLotScale-gATRLogLot)>=0.1))
   {
      Print("[ATR] ",TimeToString(TimeCurrent(),TIME_DATE|TIME_MINUTES),
            " 荒さ=",DoubleToString(R,1),"pt（確定ATR=",DoubleToString(gATRConfPt,1),"pt 今の足=",DoubleToString(gATRRawPt,1),
            "pt）基準=",DoubleToString(IptADRBasePt,1),"pt 幅x",DoubleToString(gATRScale,2),
            " ロットx",DoubleToString(gATRLotScale,2));
      gATRLogScale=gATRScale;
      gATRLogLot=gATRLotScale;
   }
}

//+------------------------------------------------------------------+
//| ATR連動ロット：基準ロット×倍率を SYMBOL_VOLUME_STEP に切り捨て、最小ロット未満にはしない
//| 基準ロットが最小ロット以下のときは縮めない（例：基準0.01はそのまま）
//+------------------------------------------------------------------+
double CalcScaledLot(double baseLot,double scale)
{
   if(scale>=1.0) return(baseLot);
   double minLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double step  =SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(baseLot<=minLot) return(baseLot);

   //小数桁数は SYMBOL_VOLUME_STEP から算出（step=0.01→2桁、0.001→3桁、1.0→0桁）
   int vdig=2;
   if(step>0)
   {
      vdig=0;
      while(vdig<8 && MathAbs(step*MathPow(10.0,vdig)-MathRound(step*MathPow(10.0,vdig)))>1e-9) vdig++;
   }

   double lot=baseLot*scale;
   if(step>0) lot=MathFloor(lot/step+1e-9)*step;
   if(lot<minLot) lot=minLot;
   return(NormalizeDouble(lot,vdig));
}

//+------------------------------------------------------------------+
//| パラメーター選択（MT4版 ParameterFunc の移植：時間帯ごとの設定を選ぶ）
//+------------------------------------------------------------------+
void ParameterFunc()
{
   //指標・ナンピンモードは毎回リセットしない（ポジション保有中は entry 時の時間帯の設定を保持）
   //初期値はグローバル宣言時のデフォルトと FgSyokai による初回ロードで担保

   if(gFNumB==0 && gFNumS==0)
   {
      //古いフラグの残留を防ぐため全て false にしてから現在の時間帯のものだけ true にする
      FgSlctT=false;
      FgSlctR=false;
      FgSlctN=false;
      if(FgTmZone=="TKYTime") FgSlctT=true;
      if(FgTmZone=="LNDTime") FgSlctR=true;
      if(FgTmZone=="NYKTime") FgSlctN=true;
   }
   else
   {
      FgSlctT=false;
      FgSlctR=false;
      FgSlctN=false;
   }

   if(SwMainMode==ModeAutoEt && FgTmZone=="TKYTime" && (FgSlctT||FgSyokai))
   {
      gLotsBseBF=IptLotsBT;
      gLotsBseSF=IptLotsST;
      gNpnMagni_modeB_F=IptNpnMagniBT;
      gNpnMagni_modeC_F=IptNpnMagniT;

      gNpnStepF_1=IptNpnStep_T_1;
      gNpnStepF_2=IptNpnStep_T_2;
      gIntvF_B1=IptNpnIntvlT_B1; gIntvF_B2=IptNpnIntvlT_B2; gIntvF_B3=IptNpnIntvlT_B3;
      gIntvF_S1=IptNpnIntvlT_S1; gIntvF_S2=IptNpnIntvlT_S2; gIntvF_S3=IptNpnIntvlT_S3;

      IptRsiPeriodF=IptRsiPeriodT;
      IptBBPeriodF=IptBBPeriodT;
      IptBBDevF=IptBBDevT;
      IptRSI_HiF=IptRSI_HiT;
      IptRSI_LoF=IptRSI_LoT;
      SwRSI_F=SwRSI_T;
      SwBB_F=SwBB_T;
      SwNpnMode_F=SwNpnMode_T;
      gNpnInhTime=IptNpnInhTime_T;
      gMaxLots=IptMaxLoti_T;
   }
   if(SwMainMode==ModeAutoEt && FgTmZone=="LNDTime" && (FgSlctR||FgSyokai))
   {
      gLotsBseBF=IptLotsBR;
      gLotsBseSF=IptLotsSR;
      gNpnMagni_modeB_F=IptNpnMagniBR;
      gNpnMagni_modeC_F=IptNpnMagniR;

      gNpnStepF_1=IptNpnStep_R_1;
      gNpnStepF_2=IptNpnStep_R_2;
      gIntvF_B1=IptNpnIntvlR_B1; gIntvF_B2=IptNpnIntvlR_B2; gIntvF_B3=IptNpnIntvlR_B3;
      gIntvF_S1=IptNpnIntvlR_S1; gIntvF_S2=IptNpnIntvlR_S2; gIntvF_S3=IptNpnIntvlR_S3;

      IptRsiPeriodF=IptRsiPeriodR;
      IptBBPeriodF=IptBBPeriodR;
      IptBBDevF=IptBBDevR;
      IptRSI_HiF=IptRSI_HiR;
      IptRSI_LoF=IptRSI_LoR;
      SwRSI_F=SwRSI_R;
      SwBB_F=SwBB_R;
      SwNpnMode_F=SwNpnMode_R;
      gNpnInhTime=IptNpnInhTime_R;
      gMaxLots=IptMaxLoti_R;
   }
   if(SwMainMode==ModeAutoEt && FgTmZone=="NYKTime" && (FgSlctN||FgSyokai))
   {
      gLotsBseBF=IptLotsBN;
      gLotsBseSF=IptLotsSN;
      gNpnMagni_modeB_F=IptNpnMagniBN;
      gNpnMagni_modeC_F=IptNpnMagniN;

      gNpnStepF_1=IptNpnStep_N_1;
      gNpnStepF_2=IptNpnStep_N_2;
      gIntvF_B1=IptNpnIntvlN_B1; gIntvF_B2=IptNpnIntvlN_B2; gIntvF_B3=IptNpnIntvlN_B3;
      gIntvF_S1=IptNpnIntvlN_S1; gIntvF_S2=IptNpnIntvlN_S2; gIntvF_S3=IptNpnIntvlN_S3;

      IptRsiPeriodF=IptRsiPeriodN;
      IptBBPeriodF=IptBBPeriodN;
      IptBBDevF=IptBBDevN;
      IptRSI_HiF=IptRSI_HiN;
      IptRSI_LoF=IptRSI_LoN;
      SwRSI_F=SwRSI_N;
      SwBB_F=SwBB_N;
      SwNpnMode_F=SwNpnMode_N;
      gNpnInhTime=IptNpnInhTime_N;
      gMaxLots=IptMaxLoti_N;
   }

   //自動モードのナンピン幅の段階判定（ポジション数に応じて毎tick更新）
   if(SwMainMode==ModeAutoEt)
   {
      if     (gFNumB>=gNpnStepF_2) gNpnIntvlF_B=gIntvF_B3;
      else if(gFNumB>=gNpnStepF_1) gNpnIntvlF_B=gIntvF_B2;
      else                         gNpnIntvlF_B=gIntvF_B1;

      if     (gFNumS>=gNpnStepF_2) gNpnIntvlF_S=gIntvF_S3;
      else if(gFNumS>=gNpnStepF_1) gNpnIntvlF_S=gIntvF_S2;
      else                         gNpnIntvlF_S=gIntvF_S1;
   }

   //-----------------------------------------
   if(SwMainMode==ModeSairyo)
   {
      g1PosiTP_B=Ipt1PosiTPSai_B;
      g1PosiTP_S=Ipt1PosiTPSai_S;

      if(gFNumB>=IptTPStep_Sai_2) gTotalTP_B=IptTotalTPSai_B3;
      if(gFNumB< IptTPStep_Sai_2) gTotalTP_B=IptTotalTPSai_B2;
      if(gFNumB< IptTPStep_Sai_1) gTotalTP_B=IptTotalTPSai_B1;

      if(gFNumS>=IptTPStep_Sai_2) gTotalTP_S=IptTotalTPSai_S3;
      if(gFNumS< IptTPStep_Sai_2) gTotalTP_S=IptTotalTPSai_S2;
      if(gFNumS< IptTPStep_Sai_1) gTotalTP_S=IptTotalTPSai_S1;

      gTotalSL_B=IptTotalSLSai_B;
      gTotalSL_S=IptTotalSLSai_S;

      gNpnMagni_modeB_F=IptNpnMagniBSai;
      gNpnMagni_modeC_F=IptNpnMagniSai;
      if(gFNumB>=IptNpnStep_Sai_2) gNpnIntvlF_B=IptNpnIntvlSai_B3;
      if(gFNumB< IptNpnStep_Sai_2) gNpnIntvlF_B=IptNpnIntvlSai_B2;
      if(gFNumB< IptNpnStep_Sai_1) gNpnIntvlF_B=IptNpnIntvlSai_B1;

      if(gFNumS>=IptNpnStep_Sai_2) gNpnIntvlF_S=IptNpnIntvlSai_S3;
      if(gFNumS< IptNpnStep_Sai_2) gNpnIntvlF_S=IptNpnIntvlSai_S2;
      if(gFNumS< IptNpnStep_Sai_1) gNpnIntvlF_S=IptNpnIntvlSai_S1;

      gNpnMaxNum=IptNpnMaxNumSai;
      SwNpnMode_F=SwNpnMode_Sai;
      gNpnInhTime=IptNpnInhTimeSai;
      gMaxLots=IptMaxLoti_Sai;
      gMaxLotDirB=IptMaxLotSaiB;
      gMaxLotDirS=IptMaxLotSaiS;
   }
   else
   {
      g1PosiTP_B=Ipt1PosiTP_B;
      g1PosiTP_S=Ipt1PosiTP_S;

      if(gFNumB>=IptTPStep_2) gTotalTP_B=IptTotalTP_B3;
      if(gFNumB< IptTPStep_2) gTotalTP_B=IptTotalTP_B2;
      if(gFNumB< IptTPStep_1) gTotalTP_B=IptTotalTP_B1;

      if(gFNumS>=IptTPStep_2) gTotalTP_S=IptTotalTP_S3;
      if(gFNumS< IptTPStep_2) gTotalTP_S=IptTotalTP_S2;
      if(gFNumS< IptTPStep_1) gTotalTP_S=IptTotalTP_S1;

      gTotalSL_B=IptTotalSL_B;
      gTotalSL_S=IptTotalSL_S;

      gNpnMaxNum=IptNpnMaxNum;
      gMaxLotDirB=IptMaxLotAutoB;
      gMaxLotDirS=IptMaxLotAutoS;
   }

   //ATR連動ナンピン幅：上で確定したナンピン幅にスケールを掛ける。設定値(gIntvF_*・入力値)は書き換えない
   //荒さは毎ティック更新（UpdateATRRoughness）、倍率も毎ティック再計算（CalcATRScales）
   UpdateATRRoughness();
   CalcATRScales();
   if(gATRScale!=1.0)
   {
      gNpnIntvlF_B=(int)MathMax(1.0,MathRound(gNpnIntvlF_B*gATRScale));
      gNpnIntvlF_S=(int)MathMax(1.0,MathRound(gNpnIntvlF_S*gATRScale));
   }

   //ATR連動ロット調整：自動モードのみ倍率を掛ける。基準ロット(gLotsBseBF/SF)は書き換えず、毎回基準から実効ロットを計算する
   gLotsBseBF_Eff=gLotsBseBF;
   gLotsBseSF_Eff=gLotsBseSF;
   if(SwMainMode==ModeAutoEt && SwADR_Lot==ModeONN && gATRLotScale<1.0)
   {
      gLotsBseBF_Eff=CalcScaledLot(gLotsBseBF,gATRLotScale);
      gLotsBseSF_Eff=CalcScaledLot(gLotsBseSF,gATRLotScale);
   }
}

//+------------------------------------------------------------------+
//| ナンピン倍率（MT4版 NanpinMagInt の移植）
//+------------------------------------------------------------------+
double NanpinMagInt(string tBS,int tMagic,double IptNpnMag)
{
   double gMagnif=0;
   double rt=0;
   int tNum=0;
   int Arym=0;
   gNextAry=0;

   for(int m=0;m<=NpnMax;m++)
   {
      if(tBS=="BUY"  && tMagic==(int)AryMgicB[m][0]){ Arym=m; break; }
      if(tBS=="SELL" && tMagic==(int)AryMgicS[m][0]){ Arym=m; break; }
   }
   if(SwMainMode==ModeSairyo)
   {
      if(Arym==0) tNum=Arym+2;
      if(Arym>=2) tNum=Arym+1;
   }
   if(SwMainMode==ModeAutoEt)
   {
      if(Arym>=1) tNum=Arym+1;
   }
   gNextAry=tNum;

   if(tNum>=30) gMagnif=tNum-1;
   else if(tNum>=1 && tNum<=2) gMagnif=1;
   else if(tNum>=3) gMagnif=tNum-1;

   rt=gMagnif*IptNpnMag;
   return(rt);
}

//+------------------------------------------------------------------+
//| 次のマジック番号の添字を決める（MT4版 NextAry_Fnc の移植）
//+------------------------------------------------------------------+
void NextAry_Fnc(string tBS,int tMagic)
{
   int tNum=0;
   int Arym=0;
   gNextAry=0;

   for(int m=0;m<=NpnMax;m++)
   {
      if(tBS=="BUY"  && tMagic==(int)AryMgicB[m][0]){ Arym=m; break; }
      if(tBS=="SELL" && tMagic==(int)AryMgicS[m][0]){ Arym=m; break; }
   }
   if(SwMainMode==ModeSairyo)
   {
      if(Arym==0) tNum=Arym+2;
      if(Arym>=2) tNum=Arym+1;
   }
   if(SwMainMode==ModeAutoEt)
   {
      if(Arym>=1) tNum=Arym+1;
   }
   gNextAry=tNum;
}

//+------------------------------------------------------------------+
//| 指値（TP）の変更（MT4版 TP_update_Fnc の移植）
//+------------------------------------------------------------------+
void TP_update_Fnc(double argTPPrice,string argDrc)
{
   for(int a=0;a<PositionsTotal();a++)
   {
      ulong tk=PositionGetTicket(a);
      if(tk==0 || !PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;

      long tMgc=PositionGetInteger(POSITION_MAGIC);
      if(!IsOwnMagicSimple(tMgc)) continue;

      long tType=PositionGetInteger(POSITION_TYPE);
      if(tType==POSITION_TYPE_BUY  && argDrc=="B") ModifyPosTP(tk,argTPPrice,tType);
      if(tType==POSITION_TYPE_SELL && argDrc=="S") ModifyPosTP(tk,argTPPrice,tType);
   }
}

//+------------------------------------------------------------------+
//| ポジションのTPを変更する（MT4版 orderModifyReliable の移植）
//| ※MT4版は「停止レベル付近」のときTPを0（削除）にしていたが、
//|   MT5版では変更せず現在のTPを保持する（要確認）
//+------------------------------------------------------------------+
bool ModifyPosTP(ulong tk,double tp,long ptype)
{
   if(!PositionSelectByTicket(tk)) return(false);

   int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   double sl=PositionGetDouble(POSITION_SL);
   double curTP=PositionGetDouble(POSITION_TP);
   tp=NormalizeDouble(tp,digits);

   if(MathAbs(curTP-tp)<=0.5*_Point && MathAbs(sl-PositionGetDouble(POSITION_SL))<=0.5*_Point)
   {
      return(true);
   }

   double stopLevel=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL);
   double judgeWide=(stopLevel*1.1)*_Point;
   double px=(ptype==POSITION_TYPE_BUY) ? xAsk : xBid;
   if(MathAbs(px-tp)<judgeWide)
   {
      Print("TP変更スキップ（停止レベル付近） ticket=",tk);
      return(true);
   }

   bool rt=trade.PositionModify(tk,sl,tp);
   if(!rt) Print("TP変更失敗 ticket=",tk," retcode=",trade.ResultRetcode()," ",trade.ResultRetcodeDescription());
   return(rt);
}

//+------------------------------------------------------------------+
//| 買いポジションを全決済（MT4版 AllPosiCloseBuy_func の移植）
//+------------------------------------------------------------------+
void CloseProfitRoll()
{
   for(int i=PositionsTotal()-1; i>=0; i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0 || !PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(!IsOwnMagicSimple(PositionGetInteger(POSITION_MAGIC))) continue;
      double tPL=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      if(tPL<=0) continue;
      if(trade.PositionClose(tk,IptSlippage))
         Print("★★★ ロールオーバー前決済 ticket=",tk,"  損益(スワップ込み)=",DoubleToString(tPL,0));
      else
         Print("ロールオーバー前決済失敗 ticket=",tk," retcode=",trade.ResultRetcode());
   }
}

//+------------------------------------------------------------------+
void AllPosiCloseBuy_func()
{
   for(int cnt=0; cnt<=5; cnt++)
   {
      for(int i=PositionsTotal()-1; i>=0; i--)
      {
         ulong tk=PositionGetTicket(i);
         if(tk==0 || !PositionSelectByTicket(tk)) continue;
         if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
         if(!IsOwnMagicSimple(PositionGetInteger(POSITION_MAGIC))) continue;
         if(PositionGetInteger(POSITION_TYPE)!=POSITION_TYPE_BUY) continue;
         if(!trade.PositionClose(tk,IptSlippage))
         {
            Print("買い決済失敗 ticket=",tk," retcode=",trade.ResultRetcode());
         }
      }
   }
   Print("★★★ All Close Buy Position ");
}

//+------------------------------------------------------------------+
//| 売りポジションを全決済（MT4版 AllPosiCloseSell_func の移植）
//+------------------------------------------------------------------+
void AllPosiCloseSell_func()
{
   for(int cnt=0; cnt<=5; cnt++)
   {
      for(int i=PositionsTotal()-1; i>=0; i--)
      {
         ulong tk=PositionGetTicket(i);
         if(tk==0 || !PositionSelectByTicket(tk)) continue;
         if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
         if(!IsOwnMagicSimple(PositionGetInteger(POSITION_MAGIC))) continue;
         if(PositionGetInteger(POSITION_TYPE)!=POSITION_TYPE_SELL) continue;
         if(!trade.PositionClose(tk,IptSlippage))
         {
            Print("売り決済失敗 ticket=",tk," retcode=",trade.ResultRetcode());
         }
      }
   }
   Print("★★★ All Close Sell Position ");
}

//+------------------------------------------------------------------+
//| 夏時間・冬時間の判定（MT4版 DetectSumWinTime_Func の移植）
//+------------------------------------------------------------------+
void DetectSumWinTime_Func(string tYYMMMDD)
{
   gSumWinTime="";
   string AryYYMMDDCur[];
   string AryMMDDSum2Win[];
   string AryMMDDWin2Sum[];

   StringSplit(tYYMMMDD,StringGetCharacter(".",0),AryYYMMDDCur);
   StringSplit(DateSum2Win,StringGetCharacter(".",0),AryMMDDSum2Win);
   StringSplit(DateWin2Sum,StringGetCharacter(".",0),AryMMDDWin2Sum);

   int MMCur=(int)AryYYMMDDCur[1];
   int DDCur=(int)AryYYMMDDCur[2];

   int MMWin2Sum=(int)AryMMDDWin2Sum[0];
   int DDWin2Sum=(int)AryMMDDWin2Sum[1];

   int MMSum2Win=(int)AryMMDDSum2Win[0];
   int DDSum2Win=(int)AryMMDDSum2Win[1];

   if(MMCur<MMWin2Sum){ gSumWinTime="Winter"; }
   else if(MMCur==MMWin2Sum)
   {
      if(DDCur<DDWin2Sum) gSumWinTime="Winter";
      else                gSumWinTime="Summer";
   }
   else if(MMWin2Sum<MMCur && MMCur<MMSum2Win){ gSumWinTime="Summer"; }
   else if(MMCur==MMSum2Win)
   {
      if(DDCur<DDSum2Win) gSumWinTime="Summer";
      else                gSumWinTime="Winter";
   }
   else if(MMSum2Win<MMCur){ gSumWinTime="Winter"; }
   else{ gSumWinTime="error"; }
}

//+------------------------------------------------------------------+
//| 時間帯の判定（開始・終了は "HH:MM"、終了が "24:00" でも可）
//+------------------------------------------------------------------+
bool IsInTimeWindow(string sttHM,string stpHM,datetime curTm,datetime todayZero)
{
   string sDate=TimeToString(todayZero,TIME_DATE);
   datetime dStt=StringToTime(sDate+" "+sttHM+":00");
   datetime dStp;
   if(stpHM=="24:00") dStp=todayZero+60*60*24;
   else               dStp=StringToTime(sDate+" "+stpHM+":00");

   if(dStt<dStp)
   {
      return(dStt<=curTm && curTm<dStp);
   }
   if(dStt>dStp)
   {
      //日をまたぐ時間帯（例：21:00〜06:00）
      return( (dStt<=curTm && curTm<todayZero+60*60*24) ||
              (todayZero<=curTm && curTm<dStp) );
   }
   return(false);
}

//+------------------------------------------------------------------+
//| 時間帯・稼働状態の判定（MT4版 TradeTimeFunc の移植）
//| 東京/ロンドン/NY の3つの時間帯ごとに、自動の稼働を決める
//+------------------------------------------------------------------+
void TradeTimeFunc()
{
   //夏時間・冬時間の判別
   DetectSumWinTime_Func(TimeToString(iTime(_Symbol,_Period,0),TIME_DATE));

   //時差適用
   int tTmDiff=0;
   if(gSumWinTime=="Summer") tTmDiff=sTimeDiffSverS;
   if(gSumWinTime=="Winter") tTmDiff=sTimeDiffSverW;
   GTmDiff=tTmDiff*60*60;
   if(MQLInfoInteger(MQL_TESTER)) gCurTime=TimeCurrent()+GTmDiff;
   else                            gCurTime=TimeGMT()+9*60*60; //ライブ時は日本時間(GMT+9)固定（PCのローカル時刻に依存しない）

   //時差適用後の曜日
   MqlDateTime str1;
   TimeToStruct(gCurTime,str1);
   gJpyYoubi=str1.day_of_week;

   //ロールオーバー前の決済時間帯（冬06:59 / 夏05:59 の日本時間）
   int tRollMin=(gSumWinTime=="Summer") ? (5*60+59) : (6*60+59);
   int tNowMin=str1.hour*60+str1.min;
   gRollWin=(tNowMin>=tRollMin-IptRollCloseBefore && tNowMin<tRollMin);

   //その日の0時
   datetime dTodayZeroSec=StringToTime(TimeToString(gCurTime,TIME_DATE));

   FgTrdTime="StpTime";
   FgTmZone="TKYTime";
   gInWin=false;

   if(IsInTimeWindow(IptOdrSttTmA,IptOdrStpTmA,gCurTime,dTodayZeroSec))
   {
      FgTmZone="TKYTime";
      gInWin=true;
      if(SwMainMode==ModeAutoEt && SwAutoEtyT==ModeONN) FgTrdTime="ActTime";
   }
   if(IsInTimeWindow(IptOdrSttTmB,IptOdrStpTmB,gCurTime,dTodayZeroSec))
   {
      FgTmZone="LNDTime";
      gInWin=true;
      if(SwMainMode==ModeAutoEt && SwAutoEtyR==ModeONN) FgTrdTime="ActTime";
   }
   if(IsInTimeWindow(IptOdrSttTmC,IptOdrStpTmC,gCurTime,dTodayZeroSec))
   {
      FgTmZone="NYKTime";
      gInWin=true;
      if(SwMainMode==ModeAutoEt && SwAutoEtyN==ModeONN) FgTrdTime="ActTime";
   }
}

//+------------------------------------------------------------------+
//| 価格差（ポイント）を価格に変換する（MT4版 gPt2K の移植）
//+------------------------------------------------------------------+
double gPt2K(double tPoint)
{
   return(tPoint*_Point);
}

//+------------------------------------------------------------------+
//| 注文の送信（MT4版 orderSendReliable の簡易移植）
//| 成功時はチケット（0より大きい値）、失敗時は0を返す
//+------------------------------------------------------------------+
long SendOrder(int cmd,double lots,long magic)
{
   trade.SetExpertMagicNumber((ulong)magic);
   trade.SetDeviationInPoints(IptSlippage);

   for(int i=0; i<3; i++)
   {
      bool ok=(cmd==OP_BUY) ? trade.Buy(lots,_Symbol,0,0,0,OrderComnt)
                            : trade.Sell(lots,_Symbol,0,0,0,OrderComnt);
      uint rc=trade.ResultRetcode();
      if(ok && (rc==TRADE_RETCODE_DONE || rc==TRADE_RETCODE_DONE_PARTIAL || rc==TRADE_RETCODE_PLACED))
      {
         return((long)trade.ResultOrder());
      }
      Print("★★★ 注文失敗 retcode=",rc," ",trade.ResultRetcodeDescription());

      //一時的なエラーのときだけ再試行する
      if(rc!=TRADE_RETCODE_REQUOTE && rc!=TRADE_RETCODE_PRICE_OFF && rc!=TRADE_RETCODE_PRICE_CHANGED &&
         rc!=TRADE_RETCODE_TIMEOUT && rc!=TRADE_RETCODE_CONNECTION &&
         rc!=TRADE_RETCODE_TOO_MANY_REQUESTS)
      {
         break;
      }
      Sleep(500);
   }
   return(0);
}

//+------------------------------------------------------------------+
//| 表示（簡易版）。第2段階でMT4版のパネルを完全移植する
//+------------------------------------------------------------------+
string dts0(double val){ return(DoubleToString(val,0)); }
string dts1(double val){ return(DoubleToString(val,1)); }
string dts2(double val){ return(DoubleToString(val,2)); }

//+------------------------------------------------------------------+
//| 文字の幅合わせ（MT4版 ComPaddingL / ComPaddingR の移植）
//+------------------------------------------------------------------+
string ComPaddingL(string msgL,int lengthL)
{
   int xL=lengthL-StringLen(msgL);
   while(xL>0){ msgL=" "+msgL; xL--; }
   return(msgL);
}

string ComPaddingR(string msgR,int lengthR)
{
   int xR=lengthR-StringLen(msgR);
   while(xR>0){ msgR=msgR+" "; xR--; }
   return(msgR);
}

//+------------------------------------------------------------------+
//| 名前の先頭（または途中）に basicName を含むオブジェクトを全削除
//+------------------------------------------------------------------+
void DelObjBseName_Func(string basicName)
{
   for(int i=ObjectsTotal(0,-1,-1)-1; i>=0; i--)
   {
      string ObjName=ObjectName(0,i,-1,-1);
      if(StringFind(ObjName,basicName)>=0) ObjectDelete(0,ObjName);
   }
}

//+------------------------------------------------------------------+
//| 1行の文字を、60文字ごとに分けてラベルとして描く（MT4版 ComDrawSepaLine）
//+------------------------------------------------------------------+
//  パネルのラベル名を今回の描画分として記録する（古い行の削除判定に使う）
string gTxtPrev[];   // 前回描いたラベル名
string gTxtCur[];    // 今回描いたラベル名

void AddTxtName(string nm)
{
   int n=ArraySize(gTxtCur);
   ArrayResize(gTxtCur,n+1);
   gTxtCur[n]=nm;
}

bool InTxtList(string &lst[], string nm)
{
   for(int k=0; k<ArraySize(lst); k++)
      if(lst[k]==nm) return true;
   return false;
}

void ComDrawSepaLine(string objname,string msgB,int X,int Y,int t2FontSize,color tColor)
{
   int len=StringLen(msgB);
   int fs=t2FontSize;
   if(32<=fs) fs=32;
   for(int i=0; i*60<len; i++)
   {
      string submsg=StringSubstr(msgB,60*i,60);
      string nm=objname+"_"+(string)i;
      AddTxtName(nm);
      //既にあるラベルは作り直さず中身だけ更新する（消して作り直すと点滅するため）
      if(ObjectFind(0,nm)<0) ObjectCreate(0,nm,OBJ_LABEL,0,0,0);
      ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,X+(BlockSize[fs]+BlockShift)*i);
      ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,Y);
      ObjectSetString(0,nm,OBJPROP_TEXT,submsg);
      ObjectSetString(0,nm,OBJPROP_FONT,FontName);
      ObjectSetInteger(0,nm,OBJPROP_FONTSIZE,fs);
      ObjectSetInteger(0,nm,OBJPROP_COLOR,tColor);
      ObjectSetInteger(0,nm,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
   }
}

//+------------------------------------------------------------------+
//| 複数行の文字を、行ごとにラベルとして描く（MT4版 CommentDataDraw_Func）
//+------------------------------------------------------------------+
void CommentDataDraw_Func(string ObjName,string msgA,int tXShift,int tYShift,color tColor,int tFontSize)
{
   //ここでは消さない（毎回消すと点滅する）。古い行は ComtDrawFinal の最後で消す
   int start=0;
   int i=0;
   msgA=msgA+"\n";
   while(i<500)
   {
      int n=StringFind(msgA,"\n",start);
      if(n==-1) break;
      string msg_unit;
      if(n-start>0) msg_unit=StringSubstr(msgA,start,n-start);
      else          msg_unit=" ";
      start=n+1;
      ComDrawSepaLine(ObjName+(string)i,msg_unit,tXShift,tYShift+i*tFontSize+i*LineSpace,tFontSize,tColor);
      i++;
   }
}

//+------------------------------------------------------------------+
//| 曜日を文字に変換（MT4版 Yobi2Str）
//+------------------------------------------------------------------+
string Yobi2Str(int tYoubi)
{
   switch(tYoubi)
   {
      case 0: return("日");
      case 1: return("月");
      case 2: return("火");
      case 3: return("水");
      case 4: return("木");
      case 5: return("金");
      case 6: return("土");
   }
   return("");
}

//+------------------------------------------------------------------+
//| 「ティックデータ待ち」などの文字（MT4版 DrawAltTextA）
//+------------------------------------------------------------------+
void DrawAltTextA(string tObjname,string tNumber,string tPeriod,string tComment,double tDispX,double tDispY,color tColor,int tFntSize,string tFntName)
{
   string Objname=tObjname+"-"+tNumber;
   DelObjBseName_Func(tObjname);
   ObjectCreate(0,Objname,OBJ_LABEL,0,0,0);
   ObjectSetString(0,Objname,OBJPROP_TEXT,tComment);
   ObjectSetString(0,Objname,OBJPROP_FONT,FontNameLnA);
   ObjectSetInteger(0,Objname,OBJPROP_FONTSIZE,tFntSize);
   ObjectSetInteger(0,Objname,OBJPROP_COLOR,tColor);
   ObjectSetInteger(0,Objname,OBJPROP_CORNER,AltChartCorner);
   ObjectSetInteger(0,Objname,OBJPROP_XDISTANCE,(long)tDispX);
   ObjectSetInteger(0,Objname,OBJPROP_YDISTANCE,(long)tDispY);
}

//+------------------------------------------------------------------+
//| エントリー・決済の情報をチャートに描く（MT4版 DrawTxt）。FgErr=ONのときだけ
//+------------------------------------------------------------------+
void DrawTxt(string objname,string msg,color tclr,double tAngle)
{
   string obj_name=IndiName1+"-txt-"+objname+TimeToString(iTime(_Symbol,_Period,0),TIME_DATE|TIME_SECONDS);
   ObjectCreate(0,obj_name,OBJ_TEXT,0,TimeCurrent(),xBid);
   ObjectSetInteger(0,obj_name,OBJPROP_COLOR,tclr);
   ObjectSetInteger(0,obj_name,OBJPROP_BACK,false);
   ObjectSetInteger(0,obj_name,OBJPROP_SELECTABLE,true);
   ObjectSetInteger(0,obj_name,OBJPROP_SELECTED,false);
   ObjectSetInteger(0,obj_name,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,obj_name,OBJPROP_FONTSIZE,9);
   ObjectSetInteger(0,obj_name,OBJPROP_ANCHOR,ANCHOR_LEFT_LOWER);
   ObjectSetDouble(0,obj_name,OBJPROP_ANGLE,tAngle);
   ObjectSetString(0,obj_name,OBJPROP_TEXT,msg);
   ObjectSetString(0,obj_name,OBJPROP_FONT,"ＭＳ　ゴシック");
}

//+------------------------------------------------------------------+
//| パネル表示（MT4版 ComtDrawFinal の移植）
//+------------------------------------------------------------------+
void ComtDrawFinal()
{
   if(ComtSW!=ModeONN) return;

   ArrayResize(gTxtCur,0);

   string msgA="";
   string msgC="";

   string msgSai=(SwMainMode==ModeSairyo) ? "裁量モード" : "自動モード";

   msgA+="JPT "+TimeToString(gCurTime,TIME_DATE|TIME_SECONDS)+" "+Yobi2Str(gJpyYoubi)+"\n";
   msgA+="--------------\n";
   msgA+=ComPaddingR(msgSai,15)+"\n\n";

   string msgTmZone="";
   if(FgTmZone=="TKYTime") msgTmZone="東京時間";
   if(FgTmZone=="LNDTime") msgTmZone="ロンドン時間";
   if(FgTmZone=="NYKTime") msgTmZone="ニューヨーク時間";
   if(SwMainMode==ModeAutoEt)
   {
      if(gInWin) msgTmZone+=(FgTrdTime=="ActTime") ? " ON" : " OFF";
      else       msgTmZone="時間外 OFF";
      msgA+=ComPaddingR(msgTmZone,15)+"\n";
   }

   msgA+=ComPaddingR("ロット　買",15)+ComPaddingL(dts2(gLotsBseBF_Eff),8)+"\n";
   msgA+=ComPaddingR("ロット　売",15)+ComPaddingL(dts2(gLotsBseSF_Eff),8)+"\n";

   if(SwMainMode==ModeAutoEt)
   {
      string msgRSI="RSI 買"+dts0(IptRSI_LoF)+" 売"+dts0(IptRSI_HiF);
      string msgBB ="BB 期間"+dts0(IptBBPeriodF)+" "+dts0(IptBBDevF)+"σ";

      string msgLogic="";
      if(SwRSI_F==ModeONN && SwBB_F==ModeOFF) msgLogic=msgRSI;
      if(SwRSI_F==ModeOFF && SwBB_F==ModeONN) msgLogic=msgBB;
      if(SwRSI_F==ModeONN && SwBB_F==ModeONN) msgLogic=msgRSI+" & "+msgBB;

      msgA+=ComPaddingR("ロジック",21)+msgLogic+"\n";
   }

   string msgNpnMode="";
   if(SwNpnMode_F==ModeNpn_A) msgNpnMode="Aパターン";
   if(SwNpnMode_F==ModeNpn_B) msgNpnMode="Bパターン";
   if(SwNpnMode_F==ModeNpn_C) msgNpnMode="Cパターン";
   if(SwNpnMode_F==ModeNpn_D) msgNpnMode="Dパターン";

   msgA+=ComPaddingR("ナンピン",18)+ComPaddingL(msgNpnMode,8)+"\n";

   if(SwNpnMode_F==ModeNpn_B) msgA+=ComPaddingR("倍率",19)+ComPaddingL(dts2(gNpnMagni_modeB_F),8)+"\n";
   if(SwNpnMode_F==ModeNpn_C) msgA+=ComPaddingR("倍率",19)+ComPaddingL(dts2(gNpnMagni_modeC_F),8)+"\n";
   msgA+=ComPaddingR("ナンピン幅 買",17)+ComPaddingL(dts2(gNpnIntvlF_B),8)+"\n";
   msgA+=ComPaddingR("ナンピン幅 売",17)+ComPaddingL(dts2(gNpnIntvlF_S),8)+"\n";
   //例：450pt x1.50/ﾛｯﾄx0.67（OFFの項目は「幅OFF」「ﾛｯﾄOFF」）。ﾛｯﾄ倍率は自動モードのときだけ表示
   string msgATR="";
   if(SwADR_Npn!=ModeONN && SwADR_Lot!=ModeONN) msgATR="OFF";
   else if(gATRHeldPt<=0)                       msgATR="未取得";
   else
   {
      msgATR=dts0(gATRHeldPt)+"pt";
      msgATR+=(SwADR_Npn==ModeONN) ? " x"+dts2(gATRScale) : " 幅OFF";
      if(SwMainMode==ModeAutoEt)
         msgATR+=(SwADR_Lot==ModeONN) ? "/ﾛｯﾄx"+dts2(gATRLotScale) : "/ﾛｯﾄOFF";
   }
   msgA+=ComPaddingR("ATR/倍率",17)+ComPaddingL(msgATR,21)+"\n";
   msgA+=ComPaddingR("ナンピン時間　",17)+ComPaddingL(dts0(gNpnInhTime),8)+"\n";
   msgA+=ComPaddingR("最大ナンピン数",12)+ComPaddingL(dts0(gNpnMaxNum),13)+"\n";
   msgA+=ComPaddingR("最大ロット数",12)+ComPaddingL(dts2(gMaxLots),14)+"\n";
   msgA+=ComPaddingR("最大ロット",13)+ComPaddingR("買：売",7)+ComPaddingL(dts2(gMaxLotDirB),8)+ComPaddingR("　： ",3)+ComPaddingL(dts2(gMaxLotDirS),8)+" [Lots]\n";
   msgA+=ComPaddingR("緊急停止",13)+ComPaddingR("買：売",7)+ComPaddingL(gStopB?"ON":"OFF",8)+ComPaddingR("　： ",3)+ComPaddingL(gStopS?"ON":"OFF",8)+"\n\n";

   msgA+=ComPaddingR("ポジション数",13)+ComPaddingR("買：売",7)+ComPaddingL(dts0(gFNumB),8)+ComPaddingR("　： ",3)+ComPaddingL(dts0(gFNumS),8)+"\n";
   msgA+=ComPaddingR("ロット数",15)+ComPaddingR("買：売",7)+ComPaddingL(dts2(gLotsB),8)+ComPaddingR("　： ",3)+ComPaddingL(dts2(gLotsS),8)+" [Lots]\n";
   msgA+="\n";

   msgA+="ブローカー  "+AccountInfoString(ACCOUNT_COMPANY)+"\n";
   msgA+=DoubleToString(SymbolInfoDouble(_Symbol,SYMBOL_TRADE_CONTRACT_SIZE),0)+"通貨/1Lot,"
        +" Min."+DoubleToString(SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN),2)+"Lot,"
        +" StpLev."+(string)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)
        +", Lev."+(string)AccountInfoInteger(ACCOUNT_LEVERAGE)
        +", StopOut "+DoubleToString(AccountInfoDouble(ACCOUNT_MARGIN_SO_SO),0)+"%\n\n";

   msgA+=ComPaddingR("Ticket",10)+ComPaddingR("Type",10)+ComPaddingL("OpenPrice",10)
        +ComPaddingL("IptLotsF",9)+ComPaddingL("Profit",10)+ComPaddingL("Magic",10)+"\n";

   //買いポジションを先に、売りポジションを後に並べる（MT4版と同じ順）
   for(int pass=0; pass<2; pass++)
   {
      long wantType=(pass==0) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
      if(pass==1 && gFNumB>0 && gFNumS>0) msgA+="--------------\n";

      for(int a=0; a<PositionsTotal(); a++)
      {
         ulong tk=PositionGetTicket(a);
         if(tk==0 || !PositionSelectByTicket(tk)) continue;
         if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
         long ptype=PositionGetInteger(POSITION_TYPE);
         if(ptype!=wantType) continue;

         msgC=(ptype==POSITION_TYPE_BUY) ? "BUY" : "SELL";
         int dg=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);

         msgA+=ComPaddingR((string)tk,10)
              +ComPaddingR(msgC,10)
              +ComPaddingL(DoubleToString(PositionGetDouble(POSITION_PRICE_OPEN),dg),10)
              +ComPaddingL(DoubleToString(PositionGetDouble(POSITION_VOLUME),2),9)
              +ComPaddingL(DoubleToString(PositionGetDouble(POSITION_PROFIT),3),10)
              +ComPaddingL(DoubleToString((double)PositionGetInteger(POSITION_MAGIC),0),10)
              +"\n";
      }
   }

   CommentDataDraw_Func("TXT-",msgA,XShift,YShift,FColor_Run,FontSize);

   //今回描かなかった古いラベル（行が減ったとき）だけ削除する
   for(int k=0; k<ArraySize(gTxtPrev); k++)
      if(!InTxtList(gTxtCur,gTxtPrev[k])) ObjectDelete(0,gTxtPrev[k]);
   ArrayResize(gTxtPrev,ArraySize(gTxtCur));
   for(int k=0; k<ArraySize(gTxtCur); k++) gTxtPrev[k]=gTxtCur[k];
}
