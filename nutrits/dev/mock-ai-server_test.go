package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestInvokeAgent_DescribeMealImage(t *testing.T) {
	body := `{"prompt": "DESCRIBE_MEAL_IMAGE: a plate of food"}`
	req := httptest.NewRequest(http.MethodPost, "/invoke-agent", strings.NewReader(body))
	rec := httptest.NewRecorder()

	invokeAgentHandler(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var resp InvokeAgentResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	// A meal description is a plain food list, NOT the nutrition-analysis JSON.
	if strings.Contains(resp.Response, "\"nutrition\"") || strings.Contains(resp.Response, "calories") {
		t.Errorf("describe response should be a food list, got analysis JSON: %s", resp.Response)
	}
	if resp.Response == "" {
		t.Errorf("describe response is empty")
	}
	if !strings.Contains(resp.Response, "grilled chicken") {
		t.Errorf("describe response missing expected food item, got: %s", resp.Response)
	}
}
