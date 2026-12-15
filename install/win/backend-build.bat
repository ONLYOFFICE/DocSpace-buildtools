@echo off
echo 
echo #####################
echo #   build backend   #
echo #####################

set SRC_PATH=%~s2

pushd %~1

  call dotnet build ASC.Web.slnx
  call dotnet build ASC.Migrations.slnx -r win-x64 -m:1 --property:OutputPath=%SRC_PATH%\services\ASC.Migration.Runner\service --no-incremental

  echo "== Build ASC.Socket.IO =="
  pushd common\ASC.Socket.IO
    call yarn install --frozen-lockfile
  popd

  echo "== Build ASC.AI.Chat =="
  pushd common\ASC.AI.Chat
    call yarn install --frozen-lockfile
  popd

  echo "== Build ASC.SsoAuth =="
  pushd common\ASC.SsoAuth
    call yarn install --frozen-lockfile
  popd

popd
