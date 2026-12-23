package service

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/rs/zerolog"
	"github.com/scriptsukron/scvpn-api/internal/config"
	"github.com/scriptsukron/scvpn-api/internal/model"
	"github.com/scriptsukron/scvpn-api/internal/repository"
)

// MonitorService defines the interface for monitoring operations.
type MonitorService interface {
	GetServiceStatus(ctx context.Context) ([]model.ServiceStatus, error)
	GetSystemInfo(ctx context.Context) (*model.SystemInfo, error)
	GetSlowDNSInfo(ctx context.Context) (*model.SlowDNSStatus, error)
	GetMonitorEntries(ctx context.Context, protocol string) ([]model.MonitorEntry, error)
}

// monitorService implements MonitorService.
type monitorService struct {
	repo   repository.AccountRepository
	config *config.Config
	logger *zerolog.Logger
}

// NewMonitorService creates a new MonitorService.
func NewMonitorService(repo repository.AccountRepository, cfg *config.Config, logger *zerolog.Logger) MonitorService {
	return &monitorService{
		repo:   repo,
		config: cfg,
		logger: logger,
	}
}

// GetServiceStatus returns the status of all services.
func (s *monitorService) GetServiceStatus(ctx context.Context) ([]model.ServiceStatus, error) {
	services := []struct {
		name string
		port string
	}{
		{"haproxy", "80, 443"},
		{"nginx", "81"},
		{"xray", "1, 2, 3"},
		{"dropbear", "109"},
		{"ssh-ws", "8888"},
		{"sshd", "22, 3303"},
		{"squid", "3128"},
		{"slowdns", "53, 5300 (UDP)"},
		{"openvpn-server@server-tcp-1194", "1194"},
		{"vnstat", ""},
		{"rsyslog", ""},
		{"firewalld", ""},
	}

	var statuses []model.ServiceStatus
	for _, svc := range services {
		status := "inactive"
		cmd := exec.CommandContext(ctx, "systemctl", "is-active", svc.name)
		if output, err := cmd.Output(); err == nil {
			if strings.TrimSpace(string(output)) == "active" {
				status = "active"
			}
		}

		statuses = append(statuses, model.ServiceStatus{
			Name:   svc.name,
			Status: status,
			Port:   svc.port,
		})
	}

	return statuses, nil
}

// GetSlowDNSInfo returns SlowDNS service and key configuration.
func (s *monitorService) GetSlowDNSInfo(ctx context.Context) (*model.SlowDNSStatus, error) {
	status := "inactive"
	cmd := exec.CommandContext(ctx, "systemctl", "is-active", "slowdns")
	if output, err := cmd.Output(); err == nil && strings.TrimSpace(string(output)) == "active" {
		status = "active"
	}

	core := "dnstt"
	if b, err := os.ReadFile("/etc/slowdns/core"); err == nil {
		if c := strings.TrimSpace(strings.ToLower(string(b))); c == "epro" {
			core = "epro"
		}
	}

	ns := ""
	if b, err := os.ReadFile("/etc/slowdns/nameserver"); err == nil {
		ns = strings.TrimSpace(string(b))
	}
	pub := ""
	if b, err := os.ReadFile("/etc/slowdns/server.pub"); err == nil {
		pub = strings.TrimSpace(string(b))
	}

	return &model.SlowDNSStatus{
		Status:     status,
		Core:       core,
		Nameserver: ns,
		PublicKey:  pub,
		Port:       "53 / 5300 UDP",
		Target:     "127.0.0.1:109 (Dropbear)",
	}, nil
}

// GetSystemInfo returns system information.
func (s *monitorService) GetSystemInfo(ctx context.Context) (*model.SystemInfo, error) {
	info := &model.SystemInfo{
		Domain: s.config.Domain(),
	}

	// IP
	cmd := exec.CommandContext(ctx, "hostname", "-I")
	if output, err := cmd.Output(); err == nil {
		info.IP = strings.TrimSpace(strings.Split(string(output), " ")[0])
	}

	// CPU
	cmd = exec.CommandContext(ctx, "awk", "-F:", "/model name/ {name=$2} END {print name}", "/proc/cpuinfo")
	if output, err := cmd.Output(); err == nil {
		info.CPU = strings.TrimSpace(string(output))
	}

	// Cores
	cmd = exec.CommandContext(ctx, "nproc")
	if output, err := cmd.Output(); err == nil {
		info.Cores, _ = strconv.Atoi(strings.TrimSpace(string(output)))
	}

	// RAM
	cmd = exec.CommandContext(ctx, "free", "-m")
	if output, err := cmd.Output(); err == nil {
		lines := strings.Split(string(output), "\n")
		if len(lines) >= 2 {
			fields := strings.Fields(lines[1])
			if len(fields) >= 3 {
				info.RAMTotal = fields[1] + " MB"
				info.RAMUsed = fields[2] + " MB"
			}
		}
	}

	// Swap
	cmd = exec.CommandContext(ctx, "free", "-m")
	if output, err := cmd.Output(); err == nil {
		lines := strings.Split(string(output), "\n")
		if len(lines) >= 3 {
			fields := strings.Fields(lines[2])
			if len(fields) >= 3 {
				info.SwapTotal = fields[1] + " MB"
				info.SwapUsed = fields[2] + " MB"
			}
		}
	}

	// Uptime
	cmd = exec.CommandContext(ctx, "uptime", "-p")
	if output, err := cmd.Output(); err == nil {
		info.Uptime = strings.TrimSpace(strings.TrimPrefix(string(output), "up "))
	}

	// OS
	cmd = exec.CommandContext(ctx, "sh", "-c", ". /etc/os-release && echo $PRETTY_NAME")
	if output, err := cmd.Output(); err == nil {
		info.OS = strings.TrimSpace(string(output))
	}

	return info, nil
}

// GetMonitorEntries returns login monitor entries for a protocol.
func (s *monitorService) GetMonitorEntries(ctx context.Context, protocol string) ([]model.MonitorEntry, error) {
	// Get active accounts
	accounts, _, err := s.repo.List(ctx, protocol, 1, 1000)
	if err != nil {
		return nil, fmt.Errorf("list accounts: %w", err)
	}

	// Parse live connections: SSH uses system sessions/auth log + ssh-ws API,
	// xray protocols use the Xray access log.
	var ipsByUser map[string][]string
	if protocol == "ssh" {
		ipsByUser = s.getSSHLoginIPs(ctx)
	} else {
		logPath := "/var/log/xray/access.log"
		var logErr error
		ipsByUser, logErr = s.parseAccessLog(logPath, 180) // 3 minute window
		if logErr != nil {
			s.logger.Warn().Err(logErr).Msg("failed to parse access log")
		}
	}

	var entries []model.MonitorEntry
	for _, account := range accounts {
		ips := ipsByUser[account.Username]
		if len(ips) == 0 {
			continue // Skip users with no active connections
		}
		sort.Strings(ips)

		entry := model.MonitorEntry{
			Username:   account.Username,
			IPCount:    len(ips),
			IPLimit:    account.LimitIP,
			IPs:        ips,
			UsedBytes:  account.UsedBytes,
			QuotaBytes: account.QuotaBytes,
			ExpiredAt:  account.ExpiredAt,
		}

		entries = append(entries, entry)
	}

	return entries, nil
}

// parseAccessLog parses the xray access log and returns IPs by user.
func (s *monitorService) parseAccessLog(logPath string, windowSec int) (map[string][]string, error) {
	file, err := os.Open(logPath)
	if err != nil {
		return nil, err
	}
	defer file.Close()

	cutoff := time.Now().Add(-time.Duration(windowSec) * time.Second)
	ipsByUser := make(map[string]map[string]bool)

	// Regex to parse log line. Xray 25.x prefixes the source network:
	//   2026/07/12 10:30:00.123456 from tcp:103.x.x.x:0 accepted ... email: user
	// Older lines omit the prefix: from 103.x.x.x:0 ...
	re := regexp.MustCompile(`^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2}).*from (tcp:|udp:)?(\[[0-9a-fA-F:]+\]|[0-9a-fA-F:.]+):\d+.*email: (\S+)$`)

	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		line := scanner.Text()
		if !strings.Contains(line, "accepted") {
			continue
		}

		matches := re.FindStringSubmatch(line)
		if len(matches) < 5 {
			continue
		}

		// Parse timestamp
		tsStr := matches[1]
		ts, err := time.Parse("2006/01/02 15:04:05", tsStr)
		if err != nil {
			continue
		}

		if ts.Before(cutoff) {
			continue
		}

		ip := strings.TrimSuffix(strings.TrimPrefix(matches[3], "["), "]")
		username := matches[4]

		if ipsByUser[username] == nil {
			ipsByUser[username] = make(map[string]bool)
		}
		ipsByUser[username][ip] = true
	}

	// Convert map[string]bool to []string
	result := make(map[string][]string)
	for user, ipMap := range ipsByUser {
		for ip := range ipMap {
			result[user] = append(result[user], ip)
		}
	}

	return result, nil
}

// getSSHLoginIPs collects live SSH client IPs per username across:
//   - direct OpenSSH sessions (ss sockets on 22/3303) mapped via /var/log/secure
//   - direct Dropbear sessions (ss sockets on 109, ignoring loopback peers)
//   - ssh-ws WebSocket sessions from the local ssh-ws API (:8081)
func (s *monitorService) getSSHLoginIPs(ctx context.Context) map[string][]string {
	pid2ssh := make(map[string]string)
	addr2ssh := make(map[string]string)
	pid2drop := make(map[string]string)
	addr2drop := make(map[string]string)
	dropIP := make(map[string]string)

	reSSH := regexp.MustCompile(`sshd(?:-session)?\[(\d+)\]: Accepted \S+ for (\S+) from (\S+) port (\d+)`)
	reDrop := regexp.MustCompile(`dropbear\[(\d+)\]: .*auth succeeded for ['"]?([^'"\s]+)['"]? from (\S+)`)
	secPaths := []string{"/var/log/secure", "/var/log/auth.log"}
	for _, p := range secPaths {
		data, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		for _, line := range strings.Split(string(data), "\n") {
			if m := reSSH.FindStringSubmatch(line); len(m) == 5 {
				pid2ssh[m[1]] = m[2]
				addr2ssh[m[3]+":"+m[4]] = m[2]
				continue
			}
			if m := reDrop.FindStringSubmatch(line); len(m) == 4 {
				pid2drop[m[1]] = m[2]
				addr := m[3]
				if strings.Contains(addr, ":") {
					addr2drop[addr] = m[2]
					if host, _, ok := splitHostPortLoose(addr); ok {
						dropIP[host] = m[2]
					}
				} else {
					dropIP[addr] = m[2]
				}
			}
		}
		break // only first available auth log
	}

	found := make(map[string]map[string]bool)
	add := func(user, ip string) {
		if user == "" || ip == "" {
			return
		}
		if found[user] == nil {
			found[user] = make(map[string]bool)
		}
		found[user][ip] = true
	}

	if out, err := exec.CommandContext(ctx, "ss", "-tnpH").Output(); err == nil {
		addrRe := regexp.MustCompile(`^(\[[0-9a-fA-F:.]+\]|[0-9a-fA-F:.]+):\d+$`)
		pidRe := regexp.MustCompile(`pid=(\d+)`)
		for _, line := range strings.Split(string(out), "\n") {
			fields := strings.Fields(line)
			local, peer := "", ""
			for _, f := range fields {
				if addrRe.MatchString(f) {
					if local == "" {
						local = f
					} else if peer == "" {
						peer = f
					}
				}
			}
			if local == "" || peer == "" {
				continue
			}
			_, lport, ok := splitHostPortLoose(local)
			if !ok {
				continue
			}
			pip, pport, ok := splitHostPortLoose(peer)
			if !ok {
				continue
			}
			pids := pidRe.FindAllStringSubmatch(line, -1)
			resolve := func(pidMap, addrMap map[string]string) string {
				for _, pm := range pids {
					if u, ok := pidMap[pm[1]]; ok {
						return u
					}
				}
				if u, ok := addrMap[pip+":"+pport]; ok {
					return u
				}
				return ""
			}
			switch lport {
			case "22", "3303":
				add(resolve(pid2ssh, addr2ssh), pip)
			case "109":
				if pip == "127.0.0.1" || pip == "::1" || pip == "::ffff:127.0.0.1" {
					continue
				}
				user := resolve(pid2drop, addr2drop)
				if user == "" {
					user = dropIP[pip]
				}
				add(user, pip)
			}
		}
	}

	// ssh-ws live sessions
	client := &http.Client{Timeout: 1500 * time.Millisecond}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "http://127.0.0.1:8081/api/sessions/active", nil)
	if err == nil {
		if resp, respErr := client.Do(req); respErr == nil {
			body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
			resp.Body.Close()
			var wsResp struct {
				Data struct {
					Sessions []struct {
						Username     string `json:"username"`
						RealClientIP string `json:"real_client_ip"`
					} `json:"sessions"`
				} `json:"data"`
			}
			if json.Unmarshal(body, &wsResp) == nil {
				for _, sess := range wsResp.Data.Sessions {
					if sess.Username == "" || sess.Username == "detecting..." || sess.RealClientIP == "" {
						continue
					}
					add(sess.Username, sess.RealClientIP)
				}
			}
		}
	}

	result := make(map[string][]string, len(found))
	for user, ipSet := range found {
		for ip := range ipSet {
			result[user] = append(result[user], ip)
		}
	}
	return result
}

func splitHostPortLoose(addr string) (string, string, bool) {
	i := strings.LastIndex(addr, ":")
	if i <= 0 || i == len(addr)-1 {
		return "", "", false
	}
	host := strings.Trim(addr[:i], "[]")
	port := addr[i+1:]
	if _, err := strconv.Atoi(port); err != nil {
		return "", "", false
	}
	if host == "" {
		return "", "", false
	}
	return host, port, true
}
