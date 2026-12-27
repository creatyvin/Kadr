Unicode true
RequestExecutionLevel user
!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!define APPKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Kadr"
Name "Kadr"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\Kadr"
SetCompressor /SOLID lzma
SetCompressorDictSize 32
SetDatablockOptimize on
BrandingText "Kadr   0.12.0"
VIProductVersion "0.12.0.0"
VIAddVersionKey "ProductName" "Kadr"
VIAddVersionKey "FileDescription" "Kadr for Windows x64"
VIAddVersionKey "CompanyName" "Kadr contributors"
VIAddVersionKey "LegalCopyright" "Copyright 2026 Kadr contributors"
VIAddVersionKey "FileVersion" "0.12.0"
VIAddVersionKey "ProductVersion" "0.12.0"
!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\Kadr.exe"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Russian"
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_ICONSTOP "Kadr requires Windows 10 or later."
    Abort
  ${EndIf}
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "Kadr requires 64-bit Windows."
    Abort
  ${EndIf}
  SetRegView 64
  SetShellVarContext current
  StrCpy $INSTDIR "$LOCALAPPDATA\Programs\Kadr"
FunctionEnd

Section "Kadr"
  SetOutPath "$INSTDIR"
  SetOverwrite on
  File /r "${FOLDER}/*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Kadr.lnk" "$INSTDIR\Kadr.exe" "" "$INSTDIR\Kadr.exe" 0
  CreateShortcut "$DESKTOP\Kadr.lnk" "$INSTDIR\Kadr.exe" "" "$INSTDIR\Kadr.exe" 0
  WriteRegStr HKCU "${APPKEY}" "DisplayName" "Kadr"
  WriteRegStr HKCU "${APPKEY}" "DisplayVersion" "0.12.0"
  WriteRegStr HKCU "${APPKEY}" "Publisher" "Kadr contributors"
  WriteRegStr HKCU "${APPKEY}" "DisplayIcon" "$INSTDIR\Kadr.exe"
  WriteRegStr HKCU "${APPKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${APPKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${APPKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${APPKEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetRegView 64
  SetShellVarContext current
  StrCmp $INSTDIR "$LOCALAPPDATA\Programs\Kadr" +2
    Abort
  ClearErrors
  Delete "$INSTDIR\Kadr.exe"
  IfErrors 0 +3
    MessageBox MB_ICONSTOP "Please quit Kadr before uninstalling."
    Abort
  Delete "$SMPROGRAMS\Kadr.lnk"
  Delete "$DESKTOP\Kadr.lnk"
  DeleteRegKey HKCU "${APPKEY}"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "com.creatyvin.Kadr"
  !include "${CLEAN}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
