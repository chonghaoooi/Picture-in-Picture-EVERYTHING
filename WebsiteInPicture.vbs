Option Explicit

Dim shell
Dim fileSystem
Dim appDirectory
Dim scriptPath
Dim command
Dim arguments
Dim index

Set shell = CreateObject("WScript.Shell")
Set fileSystem = CreateObject("Scripting.FileSystemObject")

appDirectory = fileSystem.GetParentFolderName(WScript.ScriptFullName)
scriptPath = appDirectory & "\src\WebsiteInPicture.ps1"
arguments = ""

For index = 0 To WScript.Arguments.Count - 1
    arguments = arguments & " """ & WScript.Arguments(index) & """"
Next

command = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & scriptPath & """" & arguments

shell.Run command, 0, False
