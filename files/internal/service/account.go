package service

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/rs/zerolog"
	"github.com/scriptsukron/scvpn-api/internal/config"
	"github.com/scriptsukron/scvpn-api/internal/model"
	"github.com/scriptsukron/scvpn-api/internal/repository"
)

// AccountService defines the interface for account operations.
type AccountService interface {
	GetAccount(ctx context.Context, protocol, username string) (*model.Account, error)
	CreateAccount(ctx context.Context, protocol string, req *model.CreateAccountRequest) (*model.Account, error)
	DeleteAccount(ctx context.Context, protocol, username string) error
	RenewAccount(ctx context.Context, protocol, username string, days int) (*model.Account, error)
	RecoverAccount(ctx context.Context, protocol, username string, days int) error
	UpdateAccount(ctx context.Context, protocol, username string, req *model.CreateAccountRequest) (*model.Account, error)
	ListAccounts(ctx context.Context, protocol string, page, perPage int) ([]*model.Account, int, error)
}

// accountService implements AccountService.
type accountService struct {
	repo    repository.AccountRepository
	apiRepo repository.APIRepository
	config  *config.Config
	logger  *zerolog.Logger
}

// NewAccountService creates a new AccountService.
func NewAccountService(
	repo repository.AccountRepository,
	apiRepo repository.APIRepository,
	cfg *config.Config,
	logger *zerolog.Logger,
) AccountService {
	return &accountService{
		repo:    repo,
		apiRepo: apiRepo,
		config:  cfg,
		logger:  logger,
	}
}

// GetAccount retrieves an account by protocol and username.
func (s *accountService) GetAccount(ctx context.Context, protocol, username string) (*model.Account, error) {
	account, err := s.repo.GetByUsername(ctx, protocol, username)
	if err != nil {
		return nil, fmt.Errorf("get account %s/%s: %w", protocol, username, err)
	}
	if account == nil {
		return nil, model.ErrAccountNotFound
	}
	return account, nil
}

// CreateAccount creates a new account.
func (s *accountService) CreateAccount(ctx context.Context, protocol string, req *model.CreateAccountRequest) (*model.Account, error) {
	// Check if username exists
	exists, err := s.repo.Exists(ctx, protocol, req.Username)
	if err != nil {
		return nil, fmt.Errorf("check existence: %w", err)
	}
	if exists {
		return nil, model.ErrAccountExists
	}

	// Create account based on protocol
	var account *model.Account
	switch protocol {
	case "ssh":
		account, err = s.createSSHAccount(ctx, req)
	case "vless", "vmess", "trojan":
		account, err = s.createXrayAccount(ctx, protocol, req)
	default:
		return nil, model.ErrInvalidProtocol
	}

	if err != nil {
		return nil, fmt.Errorf("create account: %w", err)
	}

	s.logger.Info().
		Str("protocol", protocol).
		Str("username", req.Username).
		Msg("account created")

	return account, nil
}

// createSSHAccount creates an SSH system user and database record.
func (s *accountService) createSSHAccount(ctx context.Context, req *model.CreateAccountRequest) (*model.Account, error) {
	// Calculate expiry (exact duration when provided, otherwise days)
	expiry := time.Now().AddDate(0, 0, req.Days)
	if req.TtlSeconds > 0 {
		expiry = time.Now().Add(time.Duration(req.TtlSeconds) * time.Second)
	}
	expiryStr := expiry.Format("2006-01-02")

	// Create system user
	cmd := exec.CommandContext(ctx, "useradd",
		"-e", expiryStr,
		"-M", "-N",
		"-s", "/usr/sbin/nologin",
		req.Username,
	)
	if output, err := cmd.CombinedOutput(); err != nil {
		return nil, fmt.Errorf("useradd failed: %s: %w", string(output), err)
	}

	// Set password
	cmd = exec.CommandContext(ctx, "chpasswd")
	cmd.Stdin = strings.NewReader(fmt.Sprintf("%s:%s", req.Username, req.Password))
	if output, err := cmd.CombinedOutput(); err != nil {
		// Rollback: delete user
		_ = exec.CommandContext(ctx, "userdel", "--force", req.Username).Run()
		return nil, fmt.Errorf("chpasswd failed: %s: %w", string(output), err)
	}

	// Create database record
	account := &model.Account{
		Protocol:  "ssh",
		Username:  req.Username,
		Secret:    req.Password,
		LimitIP:   req.LimitIP,
		ExpiredAt: expiry,
		Status:    "active",
	}

	if err := s.repo.Create(ctx, account); err != nil {
		// Rollback: delete user
		_ = exec.CommandContext(ctx, "userdel", "--force", req.Username).Run()
		return nil, fmt.Errorf("create db record: %w", err)
	}

	return account, nil
}

// createXrayAccount creates an xray client and database record.
func (s *accountService) createXrayAccount(ctx context.Context, protocol string, req *model.CreateAccountRequest) (*model.Account, error) {
	// Generate UUID if not provided
	secret := req.Secret
	if secret == "" {
		var err error
		secret, err = generateUUID()
		if err != nil {
			return nil, fmt.Errorf("generate uuid: %w", err)
		}
	}

	// Check if secret is in use
	inUse, err := s.repo.SecretInUse(ctx, secret)
	if err != nil {
		return nil, fmt.Errorf("check secret: %w", err)
	}
	if inUse {
		return nil, model.ErrSecretInUse
	}

	// Calculate quota
	var quotaBytes int64
	if req.Quota > 0 {
		quotaBytes = int64(req.Quota) * 1073741824
	}

	// Calculate expiry (exact duration when provided, otherwise days)
	expiry := time.Now().AddDate(0, 0, req.Days)
	if req.TtlSeconds > 0 {
		expiry = time.Now().Add(time.Duration(req.TtlSeconds) * time.Second)
	}

	// Add client to xray config
	if err := s.addXrayClient(ctx, protocol, req.Username, secret); err != nil {
		return nil, fmt.Errorf("add xray client: %w", err)
	}

	// Create database record
	account := &model.Account{
		Protocol:   protocol,
		Username:   req.Username,
		Secret:     secret,
		QuotaBytes: quotaBytes,
		LimitIP:    req.LimitIP,
		ExpiredAt:  expiry,
		Status:     "active",
	}

	if err := s.repo.Create(ctx, account); err != nil {
		// Rollback: remove xray client
		_ = s.removeXrayClient(ctx, protocol, req.Username)
		return nil, fmt.Errorf("create db record: %w", err)
	}

	return account, nil
}

// DeleteAccount deletes an account.
func (s *accountService) DeleteAccount(ctx context.Context, protocol, username string) error {
	// Get account first
	account, err := s.repo.GetByUsername(ctx, protocol, username)
	if err != nil {
		return fmt.Errorf("get account: %w", err)
	}
	if account == nil {
		return model.ErrAccountNotFound
	}

	// Remove from xray config if not SSH
	if protocol != "ssh" {
		if err := s.removeXrayClient(ctx, protocol, username); err != nil {
			s.logger.Warn().Err(err).Msg("failed to remove xray client during delete")
		}
	}

	// Soft delete
	if err := s.repo.Delete(ctx, protocol, username); err != nil {
		return fmt.Errorf("delete account: %w", err)
	}

	// Delete system user if SSH
	if protocol == "ssh" {
		_ = exec.CommandContext(ctx, "pkill", "-KILL", "-u", username).Run()
		cmd := exec.CommandContext(ctx, "userdel", "--force", username)
		if output, err := cmd.CombinedOutput(); err != nil {
			s.logger.Warn().Err(err).Str("output", string(output)).Msg("failed to delete system user")
		}
	}

	s.logger.Info().
		Str("protocol", protocol).
		Str("username", username).
		Msg("account deleted")

	return nil
}

// RenewAccount extends an account's expiry.
func (s *accountService) RenewAccount(ctx context.Context, protocol, username string, days int) (*model.Account, error) {
	account, err := s.repo.GetByUsername(ctx, protocol, username)
	if err != nil {
		return nil, fmt.Errorf("get account: %w", err)
	}
	if account == nil {
		return nil, model.ErrAccountNotFound
	}

	// Calculate new expiry (extend from max of now or current expiry)
	now := time.Now()
	base := account.ExpiredAt
	if base.Before(now) {
		base = now
	}
	wasInactive := account.Status != "active"
	account.ExpiredAt = base.AddDate(0, 0, days)
	account.Status = "active"

	// Reactivate xray client if it was suspended/expired (removed from config).
	if protocol != "ssh" && wasInactive {
		if err := s.addXrayClient(ctx, protocol, username, account.Secret); err != nil {
			return nil, fmt.Errorf("re-add xray client: %w", err)
		}
	}

	// Update system user expiry if SSH (recreate the user if expired/deleted).
	if protocol == "ssh" {
		if err := s.ensureSSHUser(ctx, username, account.Secret, account.ExpiredAt); err != nil {
			return nil, fmt.Errorf("update ssh system user: %w", err)
		}
	}

	if err := s.repo.Update(ctx, account); err != nil {
		return nil, fmt.Errorf("update account: %w", err)
	}

	s.logger.Info().
		Str("protocol", protocol).
		Str("username", username).
		Int("days", days).
		Time("new_expiry", account.ExpiredAt).
		Msg("account renewed")

	return account, nil
}

// RecoverAccount recovers a deleted, suspended, or expired account.
// days > 0 extends expiry from max(now, current expiry); required when the
// account is already expired (otherwise it would re-expire immediately).
func (s *accountService) RecoverAccount(ctx context.Context, protocol, username string, days int) error {
	// For recovery, we need to query without the status filter
	// Use a direct query that includes deleted accounts
	account, err := s.repo.GetByUsernameIncludingDeleted(ctx, protocol, username)
	if err != nil {
		return fmt.Errorf("get account: %w", err)
	}
	if account == nil {
		return model.ErrAccountNotFound
	}

	// Only recover deleted, suspended, or expired accounts
	if account.Status != "deleted" && account.Status != "suspended" && account.Status != "expired" {
		return fmt.Errorf("account is %s, cannot recover", account.Status)
	}

	now := time.Now()
	if days > 0 {
		base := now
		if account.ExpiredAt.After(base) {
			base = account.ExpiredAt
		}
		account.ExpiredAt = base.AddDate(0, 0, days)
	} else if !account.ExpiredAt.After(now) {
		return fmt.Errorf("%w: days is required to recover an expired account", model.ErrInvalidInput)
	}

	// Re-add to xray config / recreate SSH system user
	if protocol != "ssh" {
		if err := s.addXrayClient(ctx, protocol, username, account.Secret); err != nil {
			return fmt.Errorf("re-add xray client: %w", err)
		}
	} else {
		if err := s.ensureSSHUser(ctx, username, account.Secret, account.ExpiredAt); err != nil {
			return fmt.Errorf("restore ssh system user: %w", err)
		}
	}

	account.Status = "active"
	if err := s.repo.Update(ctx, account); err != nil {
		return fmt.Errorf("update account: %w", err)
	}

	s.logger.Info().
		Str("protocol", protocol).
		Str("username", username).
		Int("days", days).
		Msg("account recovered")

	return nil
}

// ensureSSHUser creates the system user if missing (or updates its expiry),
// keeping the password in sync with the DB secret.
func (s *accountService) ensureSSHUser(ctx context.Context, username, password string, expiry time.Time) error {
	expiryStr := expiry.Format("2006-01-02")
	if _, err := exec.CommandContext(ctx, "id", "-u", username).Output(); err != nil {
		cmd := exec.CommandContext(ctx, "useradd",
			"-e", expiryStr,
			"-M", "-N",
			"-s", "/usr/sbin/nologin",
			username,
		)
		if output, err := cmd.CombinedOutput(); err != nil {
			return fmt.Errorf("%w: %s: %v", model.ErrUserAddFailed, strings.TrimSpace(string(output)), err)
		}
		cmd = exec.CommandContext(ctx, "chpasswd")
		cmd.Stdin = strings.NewReader(fmt.Sprintf("%s:%s", username, password))
		if output, err := cmd.CombinedOutput(); err != nil {
			_ = exec.CommandContext(ctx, "userdel", "--force", username).Run()
			return fmt.Errorf("chpasswd failed: %s: %w", strings.TrimSpace(string(output)), err)
		}
		return nil
	}
	cmd := exec.CommandContext(ctx, "chage", "-E", expiryStr, username)
	if output, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("chage failed: %s: %w", strings.TrimSpace(string(output)), err)
	}
	return nil
}

// UpdateAccount updates an existing account.
func (s *accountService) UpdateAccount(ctx context.Context, protocol, username string, req *model.CreateAccountRequest) (*model.Account, error) {
	account, err := s.repo.GetByUsername(ctx, protocol, username)
	if err != nil {
		return nil, fmt.Errorf("get account: %w", err)
	}
	if account == nil {
		return nil, model.ErrAccountNotFound
	}

	// Update fields
	if req.Quota > 0 {
		account.QuotaBytes = int64(req.Quota) * 1073741824
	} else if req.Quota == 0 {
		account.QuotaBytes = 0
	}

	if req.LimitIP >= 0 {
		account.LimitIP = req.LimitIP
	}

	if req.Days > 0 {
		account.ExpiredAt = account.ExpiredAt.AddDate(0, 0, req.Days)
	}

	if err := s.repo.Update(ctx, account); err != nil {
		return nil, fmt.Errorf("update account: %w", err)
	}

	s.logger.Info().
		Str("protocol", protocol).
		Str("username", username).
		Msg("account updated")

	return account, nil
}

// ListAccounts returns a paginated list of accounts.
func (s *accountService) ListAccounts(ctx context.Context, protocol string, page, perPage int) ([]*model.Account, int, error) {
	return s.repo.List(ctx, protocol, page, perPage)
}

// sanitizeInput escapes special characters for safe use in shell commands.
func sanitizeInput(input string) string {
	// Remove or escape characters that could cause command injection
	replacer := strings.NewReplacer(
		"'", "",
		"\"", "",
		"\\", "",
		";", "",
		"&", "",
		"|", "",
		"$", "",
		"`", "",
		"(", "",
		")", "",
		"{", "",
		"}", "",
		"[", "",
		"]", "",
		"<", "",
		">", "",
		"!", "",
		"#", "",
		"\n", "",
		"\r", "",
		"\t", "",
	)
	return replacer.Replace(input)
}

// addXrayClient adds a client to the xray config.
func (s *accountService) addXrayClient(ctx context.Context, protocol, username, secret string) error {
	// Sanitize inputs to prevent command injection
	safeUsername := sanitizeInput(username)
	safeSecret := sanitizeInput(secret)

	// Build jq filter with sanitized inputs
	var filter string
	switch protocol {
	case "vless":
		filter = fmt.Sprintf(`(.inbounds[] | select(.tag=="vless-ws") | .settings.clients) += [{"id":"%s","email":"%s"}]`, safeSecret, safeUsername)
	case "vmess":
		filter = fmt.Sprintf(`(.inbounds[] | select(.tag=="vmess-ws") | .settings.clients) += [{"id":"%s","alterId":0,"email":"%s"}]`, safeSecret, safeUsername)
	case "trojan":
		filter = fmt.Sprintf(`(.inbounds[] | select(.tag=="trojan-ws") | .settings.clients) += [{"password":"%s","email":"%s"}]`, safeSecret, safeUsername)
	default:
		return model.ErrInvalidProtocol
	}

	// Read current config
	configData, err := os.ReadFile(s.config.XrayConfig)
	if err != nil {
		return fmt.Errorf("read config: %w", err)
	}

	// Apply jq filter
	cmd := exec.CommandContext(ctx, "jq", filter, s.config.XrayConfig)
	cmd.Stdin = strings.NewReader(string(configData))
	output, err := cmd.Output()
	if err != nil {
		return fmt.Errorf("jq filter: %w", err)
	}

	// Write to temp file
	tmpFile := s.config.XrayConfig + ".tmp"
	if err := os.WriteFile(tmpFile, output, 0644); err != nil {
		return fmt.Errorf("write temp file: %w", err)
	}

	// Validate with xray -test
	cmd = exec.CommandContext(ctx, s.config.XrayBinary, "-test", "-config", tmpFile)
	if output, err := cmd.CombinedOutput(); err != nil {
		os.Remove(tmpFile)
		return fmt.Errorf("xray -test failed: %s: %w", string(output), err)
	}

	// Replace config
	if err := os.Rename(tmpFile, s.config.XrayConfig); err != nil {
		return fmt.Errorf("replace config: %w", err)
	}

	// Restart xray
	cmd = exec.CommandContext(ctx, "systemctl", "restart", "xray")
	if output, err := cmd.CombinedOutput(); err != nil {
		s.logger.Warn().Err(err).Str("output", string(output)).Msg("failed to restart xray")
	}

	return nil
}

// removeXrayClient removes a client from the xray config.
func (s *accountService) removeXrayClient(ctx context.Context, protocol, username string) error {
	// Sanitize input
	safeUsername := sanitizeInput(username)

	// Build jq filter based on protocol
	var tag string
	switch protocol {
	case "vless":
		tag = "vless-ws"
	case "vmess":
		tag = "vmess-ws"
	case "trojan":
		tag = "trojan-ws"
	default:
		return model.ErrInvalidProtocol
	}

	filter := fmt.Sprintf(`(.inbounds[] | select(.tag=="%s") | .settings.clients) |= map(select(.email != "%s"))`, tag, safeUsername)

	// Read current config
	configData, err := os.ReadFile(s.config.XrayConfig)
	if err != nil {
		return fmt.Errorf("read config: %w", err)
	}

	// Apply jq filter
	cmd := exec.CommandContext(ctx, "jq", filter, s.config.XrayConfig)
	cmd.Stdin = strings.NewReader(string(configData))
	output, err := cmd.Output()
	if err != nil {
		return fmt.Errorf("jq filter: %w", err)
	}

	// Write to temp file
	tmpFile := s.config.XrayConfig + ".tmp"
	if err := os.WriteFile(tmpFile, output, 0644); err != nil {
		return fmt.Errorf("write temp file: %w", err)
	}

	// Validate with xray -test
	cmd = exec.CommandContext(ctx, s.config.XrayBinary, "-test", "-config", tmpFile)
	if output, err := cmd.CombinedOutput(); err != nil {
		os.Remove(tmpFile)
		return fmt.Errorf("xray -test failed: %s: %w", string(output), err)
	}

	// Replace config
	if err := os.Rename(tmpFile, s.config.XrayConfig); err != nil {
		return fmt.Errorf("replace config: %w", err)
	}

	// Restart xray
	cmd = exec.CommandContext(ctx, "systemctl", "restart", "xray")
	if output, err := cmd.CombinedOutput(); err != nil {
		s.logger.Warn().Err(err).Str("output", string(output)).Msg("failed to restart xray")
	}

	return nil
}

// generateUUID generates a random UUIDv4 using crypto/rand.
func generateUUID() (string, error) {
	uuid := make([]byte, 16)
	if _, err := rand.Read(uuid); err != nil {
		return "", fmt.Errorf("generate random bytes: %w", err)
	}

	// Set version (4) and variant (10xx)
	uuid[6] = (uuid[6] & 0x0f) | 0x40
	uuid[8] = (uuid[8] & 0x3f) | 0x80

	return fmt.Sprintf("%x-%x-%x-%x-%x",
		uuid[0:4], uuid[4:6], uuid[6:8], uuid[8:10], uuid[10:16]), nil
}

// generateRandomString generates a random hex string of the given length.
func generateRandomString(length int) (string, error) {
	bytes := make([]byte, (length+1)/2)
	if _, err := rand.Read(bytes); err != nil {
		return "", fmt.Errorf("generate random bytes: %w", err)
	}
	return hex.EncodeToString(bytes)[:length], nil
}
