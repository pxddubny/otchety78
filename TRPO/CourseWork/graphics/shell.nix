{ pkgs ? import <nixpkgs> {} }:

let
  # Создаём конфигурацию fontconfig, чтобы Matplotlib гарантированно
  # нашёл шрифт Liberation Serif в изолированном окружении Nix.
  fontsConf = pkgs.makeFontsConf {
    fontDirectories = with pkgs; [
      liberation_ttf
    ];
  };
in
pkgs.mkShell {
  buildInputs = [
    (pkgs.python3.withPackages (ps: with ps; [
      matplotlib
    ]))
  ];

  shellHook = ''
    export FONTCONFIG_FILE="${fontsConf}"
    echo "Окружение готово. Запустите: python3 send_message_flowchart.py"
  '';
}
