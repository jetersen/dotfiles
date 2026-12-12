{ pkgs, tools }:
let
  gh = pkgs.writeShellScriptBin "gh" ''
    set -eu
    case "$4" in
      repos/example/project/actions/runs/42/attempts/2)
        jq -n '{id:42,head_sha:env.COMMIT,workflow_id:5,run_attempt:2,repository:{full_name:"example/project"},
          status:env.STATUS, conclusion:"success"}' ;;
      repos/example/project/actions/runs/42/attempts/2/jobs?per_page=100)
        jq -n '{total_count:1,jobs:[{name:"deploy",run_id:42,run_attempt:2,head_sha:env.COMMIT,
          status:"completed",conclusion:"success",steps:[{name:"apply",status:"completed",conclusion:env.RESULT}]}]}' ;;
      *) exit 1 ;;
    esac
  '';
  ctl = pkgs.writeShellScript "systemctl" ''
    echo "LoadState=loaded"
    echo "InvocationID=$INVOCATION"
    echo "ActiveState=inactive"
    echo "Result=success"
    echo "ExecMainStatus=0"
    echo "ExecMainExitTimestampMonotonic=15"
  '';
in
pkgs.runCommand "notifier-adapters"
  {
    nativeBuildInputs = [
      tools
      gh
      pkgs.jq
    ];
  }
  ''
    export COMMIT=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa INVOCATION=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    export STATUS=in_progress RESULT=success
    jq -n '{
      watchId:"58b982c4-611f-4e51-9324-dabc6458eab9",jobId:"test",threadId:"thread",projectId:"project",scheduledTaskId:"task",
      stateDirectory:"/unused",systemctl:"${ctl}",endpointCommand:["/unused"],
      checks:[
        {kind:"github",repo:"example/project",run:42,workflowId:5,attempt:2,sha:env.COMMIT,job:"deploy",step:"apply"},
        {kind:"systemd",unit:"build.service",invocationId:env.INVOCATION}
      ],
      thenCommand:["${pkgs.coreutils}/bin/cat",env.PWD+"/result"]
    }' > config
    check() { t3-notify check --config config; }
    check | jq -e '.state == "running"'
    STATUS=completed
    RESULT=skipped check | jq -e '.state == "failed"'
    if check; then exit 1; fi
    echo '{"jobId":"test","state":"succeeded","completionValid":true,"exitCode":0}' > result
    check | jq -e '.state == "succeeded" and .completionValid and .exitCode == 0'
    if COMMIT=unrelated check; then exit 1; fi
    if INVOCATION=unrelated check; then exit 1; fi
    touch "$out"
  ''
