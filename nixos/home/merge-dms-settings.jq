. as $current
| $overlay[0] as $managed
| del(.animationSpeed, .modalAnimationSpeed, .popoutAnimationSpeed, .syncComponentAnimationSpeeds, .cornerRadius, .updaterHideWidget)
| . * $managed
| .barConfigs = (
    [$managed.barConfigs[] | . as $bar
      | ([$current.barConfigs[]? | select(.id == $bar.id)][0] // {}) as $local
      | $local * $bar
      | if ($local | has("screenPreferences")) then .screenPreferences = $local.screenPreferences else . end
    ]
    + [$current.barConfigs[]? | select(.id as $id | ($managed.barConfigs | map(.id) | index($id)) == null)]
  )
| (.appIdSubstitutions // $appIdDefaults[0]) as $base
| .appIdSubstitutions = (
    $base + [
        {pattern: "com.github.th_ch.youtube_music", replacement: "pear-desktop", type: "exact"}
        | select(.pattern as $pattern | all($base[]; .pattern != $pattern))
    ]
  )
| ($current.notificationRules // []) as $existingRules
| .notificationRules = (
    $existingRules + [
      $managed.notificationRules[]?
      | select(. as $rule | all($existingRules[]; .field != $rule.field or .matchType != $rule.matchType or .pattern != $rule.pattern))
    ]
  )
