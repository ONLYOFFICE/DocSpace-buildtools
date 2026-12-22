@echo off

PUSHD %~dp0..\..
set servicepath=%cd%\server\common\services\ASC.Identity\bin\Debug\ASC.Identity.exe urls=http://0.0.0.0:8080;http://0.0.0.0:9090 $STORAGE_ROOT=%cd%\Data log:dir=%cd%\Logs log:name=identity pathToConf=%cd%\buildtools\config core:products:folder=%cd%\server\products