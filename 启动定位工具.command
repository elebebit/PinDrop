#!/bin/bash
cd "$(dirname "$0")" || exit 1

echo "正在构建 PinDrop…"
if ! ./build.sh; then
  echo
  echo "构建失败，请保留此窗口查看上面的错误。"
  read -r -p "按回车键关闭窗口…" _
  exit 1
fi

echo "正在打开应用…"
if ! open "$PWD/build/PinDrop.app"; then
  echo
  echo "应用打开失败，请保留此窗口查看上面的错误。"
  read -r -p "按回车键关闭窗口…" _
  exit 1
fi
