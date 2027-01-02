package utils

import (
	api "renovate-operator/api/v1alpha1"
	"renovate-operator/internal/types"
	"testing"
)

func TestPendingEventSurvivesRun(t *testing.T) {
	for _, terminal := range []api.RenovateProjectStatus{api.JobStatusCompleted, api.JobStatusFailed} {
		t.Run(string(terminal), func(t *testing.T) {
			state := &api.RenovateProjectState{Status: api.JobStatusRunning}
			for range 3 {
				GetUpdateStatusForProject(state, &types.RenovateStatusUpdate{Status: api.JobStatusScheduled, Priority: 1})
			}
			if state.Status != api.JobStatusRunning || state.Priority != 1 {
				t.Fatalf("event interrupted running job: %+v", state)
			}
			GetUpdateStatusForProject(state, &types.RenovateStatusUpdate{Status: terminal})
			if state.Status != api.JobStatusScheduled {
				t.Fatalf("follow-up event lost: %+v", state)
			}
			GetUpdateStatusForProject(state, &types.RenovateStatusUpdate{Status: api.JobStatusRunning})
			if state.Priority != 0 {
				t.Fatal("pending request was not consumed")
			}
			GetUpdateStatusForProject(state, &types.RenovateStatusUpdate{Status: terminal})
			if state.Status != terminal {
				t.Fatal("job reran without another event")
			}
		})
	}
}

func TestMergeFollowUpAndFullScan(t *testing.T) {
	merge := &types.RenovateStatusUpdate{Status: api.JobStatusScheduled, Priority: api.MergeRebasePriority}
	state := &api.RenovateProjectState{Status: api.JobStatusRunning}
	GetUpdateStatusForProject(state, merge)
	GetUpdateStatusForProject(state, &types.RenovateStatusUpdate{Status: api.JobStatusCompleted})
	if state.Priority != api.MergeRebasePriority || state.Status != api.JobStatusScheduled {
		t.Fatalf("lost merge guard: %+v", state)
	}
	for _, priority := range []int32{0, 1, 2} {
		state.Priority = api.MergeRebasePriority
		GetUpdateStatusForProject(state, &types.RenovateStatusUpdate{Status: api.JobStatusScheduled, Priority: priority})
		GetUpdateStatusForProject(state, merge)
		if state.Priority != priority {
			t.Fatalf("merge replaced full scan at priority %d", priority)
		}
	}
}
