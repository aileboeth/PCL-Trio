; PCL Trio's setup: installs for the current user only (no administrator rights), because the launcher keeps its data
; beside itself and replaces its own exe when it updates. Built by build-installer.ps1, which passes VERSION, EXE and OUT.
Unicode true
!include MUI2.nsh
!include FileFunc.nsh

!define NAME "PCL Trio"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\PCLTrio"

Name "${NAME}"
OutFile "${OUT}"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\PCL Trio"
InstallDirRegKey HKCU "${KEY}" "InstallLocation"
SetCompressor /SOLID lzma
ManifestDPIAware true
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "${NAME}"
VIAddVersionKey "FileDescription" "${NAME} 安装程序"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "第三方修改版，基于 PCL Symbio Edition"

!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TEXT "这会在你的电脑上安装 PCL Trio ${VERSION}。$\r$\n$\r$\nJava 版、基岩版和 Rust 版 Minecraft 共用一个启动器。$\r$\n$\r$\n它是基于 PCL Symbio Edition 的第三方修改版，不是 PCL 官方版本。"
!insertmacro MUI_PAGE_WELCOME
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE CheckFolder
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\PCL Trio.exe"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

; The exe can't be replaced while it runs. A silent setup stops with exit code 3 instead of asking.
!macro WAIT_CLOSED UN
Function ${UN}WaitClosed
  again:
  IfFileExists "$INSTDIR\PCL Trio.exe" 0 done
  ClearErrors
  FileOpen $0 "$INSTDIR\PCL Trio.exe" a
  IfErrors 0 free
  IfSilent 0 +3
  SetErrorLevel 3
  Quit
  MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "PCL Trio 正在运行，请先关闭它。" IDRETRY again
  Quit
  free:
  FileClose $0
  done:
FunctionEnd
!macroend
!insertmacro WAIT_CLOSED ""
!insertmacro WAIT_CLOSED "un."

; The launcher writes beside itself, so a folder such as Program Files doesn't work.
Function CheckFolder
  CreateDirectory "$INSTDIR"
  ClearErrors
  FileOpen $0 "$INSTDIR\.write-test" w
  IfErrors 0 ok
  MessageBox MB_OK|MB_ICONEXCLAMATION "没有权限写入这个文件夹。PCL Trio 的设置和更新都保存在自己的文件夹里，请换一个位置。"
  Abort
  ok:
  FileClose $0
  Delete "$INSTDIR\.write-test"
FunctionEnd

Section "PCL Trio" SecMain
  SectionIn RO
  Call WaitClosed
  SetOutPath "$INSTDIR"
  File "/oname=PCL Trio.exe" "${EXE}"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\PCL Trio.lnk" "$INSTDIR\PCL Trio.exe"
  WriteRegStr HKCU "${KEY}" "DisplayName" "${NAME}"
  WriteRegStr HKCU "${KEY}" "DisplayIcon" "$INSTDIR\PCL Trio.exe"
  WriteRegStr HKCU "${KEY}" "Publisher" "aileboeth"
  WriteRegStr HKCU "${KEY}" "URLInfoAbout" "https://github.com/aileboeth/PCL-Trio"
  WriteRegStr HKCU "${KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
  ; No DisplayVersion: the launcher updates itself, so the number would soon be wrong.
SectionEnd

Section "桌面快捷方式" SecDesktop
  CreateShortcut "$DESKTOP\PCL Trio.lnk" "$INSTDIR\PCL Trio.exe"
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain} "启动器本体。Rust 版在启动器里一键安装。"
  !insertmacro MUI_DESCRIPTION_TEXT ${SecDesktop} "在桌面上放一个快捷方式。"
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; Worlds, settings and accounts stay: only what can be downloaded again is removed.
Section "Uninstall"
  Call un.WaitClosed
  Delete "$INSTDIR\PCL Trio.exe"
  Delete "$INSTDIR\PCLTrio\PCL Trio Update.exe"
  RMDir /r "$INSTDIR\rust"
  Delete "$INSTDIR\uninstall.exe"
  Delete "$SMPROGRAMS\PCL Trio.lnk"
  Delete "$DESKTOP\PCL Trio.lnk"
  DeleteRegKey HKCU "${KEY}"
  RMDir "$INSTDIR"
  IfFileExists "$INSTDIR\*.*" 0 end
  IfSilent end
  MessageBox MB_OK|MB_ICONINFORMATION "存档、设置和游戏文件还留在：$\r$\n$INSTDIR$\r$\n$\r$\n不需要的话可以自己删除这个文件夹。"
  end:
SectionEnd
