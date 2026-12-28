Unicode true
RequestExecutionLevel user
!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!include "FileFunc.nsh"
Var Update
Var StageFolder
Var OldFolder
!define APPKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Kadr"
Name "Kadr"
OutFile "${OUT}"
!if "${SIGN_SCRIPT}" != ""
  !uninstfinalize 'bash "${SIGN_SCRIPT}" "%1"' = 0
!endif
InstallDir "$LOCALAPPDATA\Programs\Kadr"
SetCompressor /SOLID lzma
SetCompressorDictSize 32
SetDatablockOptimize on
BrandingText "Kadr   0.15.0"
VIProductVersion "0.15.0.0"
VIAddVersionKey "ProductName" "Kadr"
VIAddVersionKey "FileDescription" "Kadr for Windows x64"
VIAddVersionKey "CompanyName" "Kadr contributors"
VIAddVersionKey "LegalCopyright" "Copyright 2026 Kadr contributors"
VIAddVersionKey "FileVersion" "0.15.0"
VIAddVersionKey "ProductVersion" "0.15.0"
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
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/KADRUPDATE" $1
  IfErrors done
  IfFileExists "$INSTDIR\Kadr.exe" +2
    Abort
  StrCpy $Update "yes"
  GetTempFileName $StageFolder "$LOCALAPPDATA\Programs"
  IfErrors failed
  Delete "$StageFolder"
  StrCpy $OldFolder "$StageFolder.previous"
  IfFileExists "$OldFolder" failed done
  failed:
    Abort
  done:
  ClearErrors
FunctionEnd

Section "Kadr"
  ${If} $Update == "yes"
    SetOutPath "$StageFolder"
  ${Else}
    SetOutPath "$INSTDIR"
  ${EndIf}
  SetOverwrite on
  File /r "${FOLDER}/*"
  WriteUninstaller "$OUTDIR\Uninstall.exe"
  ${If} $Update == "yes"
    IfErrors failed
    SetOutPath "$LOCALAPPDATA\Programs"
    StrCpy $2 60
    wait:
      Sleep 500
      ClearErrors
      Rename "$INSTDIR" "$OldFolder"
      IfErrors 0 replace
      IntOp $2 $2 - 1
      IntCmp $2 0 failed failed wait
    replace:
      ClearErrors
      Rename "$StageFolder" "$INSTDIR"
      IfErrors 0 cleanup
      Rename "$OldFolder" "$INSTDIR"
    failed:
      SetErrorLevel 1
      Abort
    cleanup:
      Push $INSTDIR
      StrCpy $INSTDIR "$OldFolder"
      !include "${CLEAN}"
      Delete "$INSTDIR\Uninstall.exe"
      RMDir "$INSTDIR"
      Pop $INSTDIR
      SetOutPath "$INSTDIR"
  ${EndIf}
  CreateShortcut "$SMPROGRAMS\Kadr.lnk" "$INSTDIR\Kadr.exe" "" "$INSTDIR\Kadr.exe" 0
  CreateShortcut "$DESKTOP\Kadr.lnk" "$INSTDIR\Kadr.exe" "" "$INSTDIR\Kadr.exe" 0
  WriteRegStr HKCU "${APPKEY}" "DisplayName" "Kadr"
  WriteRegStr HKCU "${APPKEY}" "DisplayVersion" "0.15.0"
  WriteRegStr HKCU "${APPKEY}" "Publisher" "Kadr contributors"
  WriteRegStr HKCU "${APPKEY}" "DisplayIcon" "$INSTDIR\Kadr.exe"
  WriteRegStr HKCU "${APPKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${APPKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${APPKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${APPKEY}" "NoRepair" 1
  ${If} $Update == "yes"
    ${GetParameters} $0
    ClearErrors
    ${GetOptions} $0 "/KADRRESTART" $1
    IfErrors +2
      Exec '"$INSTDIR\Kadr.exe"'
  ${EndIf}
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
