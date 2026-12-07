package main

// uiIssue keeps the localized message key independent of the diagnostic text.
// Value is a bounded numeric parameter for errors with an HTTP status or limit.
type uiIssue struct {
	Code    string `json:"code"`
	Message string `json:"message"`
	Value   int    `json:"value,omitempty"`
}

func (issue *uiIssue) Error() string { return issue.Message }

func issue(code, message string) *uiIssue {
	return &uiIssue{Code: code, Message: message}
}

func issueWithValue(code, message string, value int) *uiIssue {
	return &uiIssue{Code: code, Message: message, Value: value}
}

func issueFor(err error) *uiIssue {
	if known, ok := err.(*uiIssue); ok {
		return known
	}
	return issue("unknown", err.Error())
}

func (result *probeResult) setIssue(err error) {
	result.Issue = issueFor(err)
	result.Message = result.Issue.Message
}

func (result probeResult) hasIssue(code string) bool {
	return result.Issue != nil && result.Issue.Code == code
}

func resultWithIssue(status string, err error) probeResult {
	result := probeResult{Status: status}
	result.setIssue(err)
	return result
}
