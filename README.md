# aarontool

aarontool 是一個 Flutter Android 工具 app，主功能是 GPS 定位鬧鐘，適合通勤、下車提醒、到站提醒與離開指定區域提醒。

目前專案以 Android 實機使用為主，核心邏輯集中在 lib/main.dart。

## 專案現況

- 已完成 Android 版主要功能開發
- 可成功建置 debug APK
- 可透過 adb 覆蓋安裝到已連線手機
- iOS 目前未進行打包，Windows 環境也無法直接產出可安裝的 ipa

## 目前功能

- 在地圖中點選位置作為鬧鐘目標
- 搜尋地點並快速帶入座標
- 手動輸入經緯度建立目標位置
- 取得目前位置並快速填入目標
- 設定鬧鐘名稱與家 / 公司 / 學校常用位置
- 儲存多組 GPS 鬧鐘並加入最愛
- 已儲存鬧鐘支援搜尋與排序
- 已儲存鬧鐘顯示座標與反查地址
- 支援到達目標位置 / 離開目標位置兩種觸發模式
- 支援僅前台 / Android 背景持續定位監看
- 背景定位間隔固定為 10 秒
- 支援 GPS 優先 / 混合定位 / 基地台省電模式
- 支援系統鬧鐘、自訂鈴聲、音樂檔案
- 支援不震動 / 持續震動 / 間歇震動
- 支援亮屏提醒
- 接上耳機時提醒音優先從耳機輸出
- 鬧鐘觸發時顯示可停止的彈窗
- 歷史觸發記錄
- 位置分享（可傳送地圖連結）
- 電池電量監控與低電量提醒
- 夜間模式 / 淺色模式切換
- 左側抽屜導覽切換鬧鐘設定、常用位置、最愛、已儲存鬧鐘、歷史與設定
- 從常用位置、最愛目的地、已儲存鬧鐘啟動後，會自動切回鬧鐘頁並捲到監看狀態卡
- 抽屜底部提供離開程式按鈕，會先停止監看、提醒與計時器再退出

## 目前 UI 結構

- 鬧鐘設定：搜尋、選點、表單編輯、啟動目前表單鬧鐘
- 常用位置：家 / 公司 / 學校快速啟動
- 最愛目的地：常用鬧鐘快速啟動
- 已儲存鬧鐘：搜尋、排序、啟動、載入編輯、分享、刪除
- 歷史記錄：查看最近觸發紀錄
- 設定：通知 / 定位 / 介面三個子分類

## 背景執行說明

Android 版已改成前景服務模式，啟動 GPS 鬧鐘後可以在背景持續監看位置。

若要穩定背景執行，請確認：

- 系統定位權限設為永遠允許
- 不要把 app 加入省電限制
- GPS 服務保持開啟

若使用前景監看模式，App 離開前景時會自動停止監看。

## 離線使用說明

- 已儲存的目標位置在無網路時仍可透過 GPS 離線監看與觸發
- 地圖新瓦片與新地址搜尋仍需網路

## 搜尋與地址來源

- 主要搜尋來源：Nominatim / OpenStreetMap
- 備援搜尋來源：ArcGIS Geocode
- 地址反查：Nominatim reverse geocoding

注意：免費資料源對某些公司名稱或 POI 名稱的命中率，可能仍不如 Google Maps。

## 開發指令

```bash
flutter pub get
flutter test
flutter build apk --debug --dart-define APP_BUILD_VERSION=yyyyMMdd-HHmmss
```

APK 預設會輸出到 build/app/outputs/flutter-apk/app-debug.apk。

## adb 安裝

如果電腦上有多個 adb，建議優先使用 Android SDK 版本：

```powershell
C:\Android\platform-tools\adb.exe install -r build\app\outputs\flutter-apk\app-debug.apk
```

- install -r 代表覆蓋安裝
- 會保留現有 App 資料

## 重要檔案

- lib/main.dart：Flutter 主程式與大部分功能
- android/app/src/main/kotlin/com/example/aarontool/MainActivity.kt：耳機偵測與原生音訊路由
- android/app/src/main/AndroidManifest.xml：定位、背景與提醒所需權限
- test/widget_test.dart：基本 smoke test

## 下次接手時可先看這裡

- 最新 debug APK 路徑：build/app/outputs/flutter-apk/app-debug.apk
- 專案主要改動集中在 lib/main.dart
- 若要重新建置，先執行 flutter pub get，再執行 debug build
- 若要直接裝手機，用 C:\Android\platform-tools\adb.exe install -r
- 若下次重開 VS Code，要延續本次需求與狀態，優先看這份 README
