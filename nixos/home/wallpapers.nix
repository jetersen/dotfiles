let
  github = source: file: hash: {
    url = "https://raw.githubusercontent.com/${source}${file}";
    inherit hash;
  };
  dharmx = github "dharmx/walls/e8d8a42e4fbecb2cf9619995edbc7ce19610bbd8/";
  omarchy = github "basecamp/omarchy/f4378f0de5b44d331ee943746a97872b718a6c18/themes/";
  catppuccin = github "zhichaoh/catppuccin-wallpapers/1023077979591cdeca76aae94e0359da1707a60e/landscapes/";
  orangci = github "orangci/walls/f61033f92cc24c60aebd306e113eb2aacd498c0f/";
  wallpaperBank = github "JaKooLit/Wallpaper-Bank/c5e1780c29adca428dc4ca2d970bd1a6a09f18f3/wallpapers/";
  aesthetic = github "D3Ext/aesthetic-wallpapers/e34f05935c5b768f4c016b0893924d18ec1dba61/images/";
in
{
  "ember-planet.jpg" =
    dharmx "solarized/a_planet_in_the_sky.jpg" "sha256-TqDGZCefIVRcPA605I9dY8GIekY8ewZwLUi5Vndv16s=";

  "cosmic.jpg" =
    omarchy "ethereal/backgrounds/1-cosmic.jpg" "sha256-DbAgl8jd06jAKdGLGORZStKJKLL6ZOveeTSZetd/m9A=";
  "milad-fakurian.jpg" =
    omarchy "tokyo-night/backgrounds/3-milad-fakurian.jpg" "sha256-KGjGdDS84QmkhjpH838wJZb+Nt8zQwtQi3TIAMNo8lo=";
  "pawel-czerwinski.jpg" =
    omarchy "tokyo-night/backgrounds/2-pawel-czerwinski.jpg" "sha256-acxN1KQHwH9VRgD549BP7AKTuMiF3dhR/lg+/C6ty1I=";
  "sunset-lake.png" =
    omarchy "tokyo-night/backgrounds/1-sunset-lake.png" "sha256-Bt+5/OAp7DWttA6jk5KWd3wrFA0SMrWhaXsVBS1XU2I=";
  "swirl-buck.jpg" =
    omarchy "tokyo-night/backgrounds/0-swirl-buck.jpg" "sha256-Skzlumwih3HIlDlxC/qBAFeR08T3amJIHk0Ak5twLjw=";

  "clearnight.jpg" =
    catppuccin "Clearnight.jpg" "sha256-scfoYBzVdRH4NytizwI938JFbfayeIdsne0FYCdsnfk=";
  "cloudsnight.jpg" =
    catppuccin "Cloudsnight.jpg" "sha256-jBv9iKBVQbgd1cmv+ubiJQH7qydRJZTShmwzEiJJcDA=";
  "rainnight.jpg" = catppuccin "Rainnight.jpg" "sha256-rv5A1MY2NMg3whMXD3eHcL0AnUnosTuRPUbLxEOqV4I=";
  "shaded-landscape.png" =
    catppuccin "shaded_landscape.png" "sha256-EZmkN1HxI00/uS7PYU+/NN4sBzNNP901WJEET1G92to=";

  "forest-glow.jpg" = orangci "dark-forest.jpg" "sha256-nMcwyLN6APgCJjHLwAL6jNX0XAZpcSl2T0P7PEOg23w=";
  "meteor-shower.jpg" =
    orangci "flying-comets-clouds.jpg" "sha256-dNzY8H5WeURSBjRNhvHaLIQbJ/MFQvY6BE6yJ1N+H3Q=";
  "misty-boat.jpg" = orangci "misty-boat.jpg" "sha256-Uh919ZBooJr6TjYuVhB6B0eMuSS7VVica9SAkdM+5uI=";
  "moon-beach.png" = orangci "moon-beach.png" "sha256-JyY8dSQJLyFKjmaNI64xHmGFTg9GPz5wsNwAIxUCpJs=";
  "puffy-stars.jpg" = orangci "puffy-stars.jpg" "sha256-gf8oJW321Xl0TzuxSkJun3/uM4+pWd7pZ9vap0aN4O4=";
  "railroad-horizon.png" =
    orangci "railroad-horizon.png" "sha256-sOxYtzIe4SLorNGbOR3/DX6DP6e64JWT0wLTQPjU3Vo=";
  "river-valley.jpg" =
    orangci "nature-valley-2.jpg" "sha256-Rmw0l0xxxbmhQjF66+xSCW+0/Kx/VEUFDiWBqRzOtrg=";
  "snowflakes.jpg" = orangci "snowflakes.jpg" "sha256-JhmDU1jJ9pSW1b/EdOExvEP+zEqCHXmwdjsJng4B73Y=";

  "alpine-lake.png" =
    wallpaperBank "Fantasy-Lake2.png" "sha256-kJKNtiFJDGwL1a+3X/kxN5tmztF9UAMq2a1f4B5n+Fc=";
  "aurora-arch.jpg" =
    wallpaperBank "Northern%20Lights7.jpg" "sha256-y9oODtMgDf4h8Cs6S4gNt+uopVcjk3U2xrLveura3N0=";
  "aurora-pines.png" =
    wallpaperBank "Northern%20Lights3.png" "sha256-detKm+k/RuAjSrkc02d1jtYOeC6l+BTkdhCRwDvpkW4=";
  "blue-valley.png" =
    wallpaperBank "Dynamic-Wallpapers/Dark/Forest-Dark.png" "sha256-WEaLUqIx0QAO/+7BvyWTqtDeZo5txRWOiSCxwxLbqsE=";
  "celestial-falls.png" =
    wallpaperBank "Fantasy-Waterfall.png" "sha256-WWfqhQ0boZSEsih9JCbcSJhM2baCgHuAay9JLhRPVRc=";
  "cherry-river.png" =
    wallpaperBank "River-Moutains-Cherry-Blosums.png" "sha256-EYQYI6orJOCtV7N+YIp0wvYHuNwLKpQW9MQ0lC5VP3k=";
  "comets.jpg" =
    wallpaperBank "Comets-of-that-night.jpg" "sha256-DD7JLegOt+xR9GcWAqv+MQcnXphu9uBsztSqbkbrITo=";
  "coral-reef.jpg" = wallpaperBank "sea1.jpg" "sha256-TuxTpKD7x1P1lpBKjdrYPV+/Acod+o0F/0t2fUrf1Do=";
  "dawn-valley.png" =
    wallpaperBank "Dynamic-Wallpapers/Light/Forest-Light.png" "sha256-MUN9AHHAS2M0O/UUCKD8xIJS1ELqQuqVfxortRaXWfs=";
  "desert-aurora.png" =
    wallpaperBank "Dynamic-Wallpapers/Dark/Dessert-Dark.png" "sha256-S9BZ75dGfJcjtWZ/2cbVikvzkeJImr1PDpO1YIoYjdY=";
  "eclipse-valley.jpeg" =
    wallpaperBank "Fantasy%20-%20Mountain%20Sky.jpeg" "sha256-ZCocQbbvYCj/T0doaHOaamI8n3GQTztNTO1CVzyRlGQ=";
  "lookout-tower.png" =
    wallpaperBank "Tower-Night.png" "sha256-l5bR2ZkpvhNnhI9cne7en72E9XvEN54GAf4hAjSPYvk=";
  "moonlit-waterfall.jpg" =
    wallpaperBank "StaryNightMoon.jpg" "sha256-bxvmFJ9lr+y5xdq+yHCzEOGxBndhjWxbaDhpEjFJNqo=";
  "mount-fuji.png" =
    wallpaperBank "Dynamic-Wallpapers/Dark/Fuji-Dark.png" "sha256-DmffQt6U0MsfXSVJzNpOYcLNH3KsSfDhwQMPXpNJjjU=";
  "mountain-halo.jpeg" =
    wallpaperBank "purple-circle-mountain.jpeg" "sha256-pTbBJzYGoRpoqBnPHHEihRMDFbdv93i+nx3qZMKAGrQ=";
  "mountain-lake.jpeg" =
    wallpaperBank "Fantasy%20-%20Mountain%20Lake.jpeg" "sha256-C0X5Tpym0upLCL8nIS+VB2BE6PC1HByIMuNOqTVzSf4=";
  "mountain-observatory.png" =
    wallpaperBank "Fantasy-Lanscape-Night.png" "sha256-Qo5bLNsen+k4r9BOXH0IrRkyQUyr38LIUSfEdYUhnLA=";
  "neon-street.jpg" =
    wallpaperBank "Purple-night-street-view.jpg" "sha256-CLJZq7O07Odvwm6UB/A/lZvsjp2qxgh1VpqrPTYrrAo=";
  "night-city.jpg" =
    wallpaperBank "Night-City.jpg" "sha256-vKhCVt452UFyFAhlNbDlLhQj7IW1JIhQ4Ah36NClC2E=";
  "northern-lights.png" =
    wallpaperBank "Northern%20Lights6.png" "sha256-y2BEQIfWd5tLddTvQt242tLnsEdZFr1mpOf2YRFYiLg=";
  "red-eclipse.png" =
    wallpaperBank "Red_Eclipse.png" "sha256-HaWqhj9xRsUZ/tVrJCsAEzixSVEyRa57L1438R1Mbbk=";
  "ringed-horizon.png" =
    wallpaperBank "Purple-sea-moon-stars.png" "sha256-43zZvFRKaJ885kU3Cqo4l3Z7N1Cuk0z3cGIvHKLtXTM=";
  "snow-valley.png" =
    wallpaperBank "Fantasy-Snow-Valley.png" "sha256-sk7/LnyvEak2L1mweczqNyPpy4knhvn+Ehwzb6IwLk8=";
  "violet-coast.png" =
    wallpaperBank "Dynamic-Wallpapers/Dark/Beach-Dark.png" "sha256-+A7fhuSBFrQ9vrgvSFLDxWihrWgDCLgeVoeLpjBnJD4=";

  "aurora.png" = aesthetic "aurora_v02.png" "sha256-WFKWj7pIWgHEeTp6XyYoOA9WPfMI33Tww0aIkQ0fzIo=";
  "neon-lights.jpg" =
    aesthetic "neon-lights.jpg" "sha256-aS8I7BJZTJWc200Hfy9YvO1fkx7/L01xrzanJbjyzZs=";
  "neon-portal.jpg" =
    aesthetic "neon-circle.jpg" "sha256-CWrS1oYxa1OJu0onxXXybuq56+rrt187AtGlQ6mqUp8=";
  "sakura-gate.jpg" = aesthetic "japan3.jpg" "sha256-arp5iekuqsleBskYaARfNbdZF8ejM7s9R0Ts3MoUEaM=";
}
