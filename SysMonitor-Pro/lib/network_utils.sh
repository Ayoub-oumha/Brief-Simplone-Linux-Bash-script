#!/bin/bash
# SysMonitor Pro - Module utilitaires réseau
# lib/network_utils.sh

# === CHARGEMENT DES DÉPENDANCES ===
SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
source "$SCRIPT_DIR/logger.sh" 2>/dev/null || {
    echo "Erreur: Impossible de charger le système de logging" >&2
    exit 1
}

# === VARIABLES GLOBALES ===
declare -A NETWORK_METRICS
declare -A INTERFACE_STATUS
declare -A CONNECTIVITY_RESULTS
declare -A PORT_SCAN_RESULTS
declare -A NETWORK_ALERTS

# === TEST DE CONNECTIVITÉ RÉSEAU ===

check_network_connectivity() {
    log_debug "Début test de connectivité réseau"
    
    local total_targets=0
    local successful_pings=0
    local failed_targets=()
    
    # Réinitialisation des résultats
    CONNECTIVITY_RESULTS=()
    
    # Test de connectivité pour chaque cible
    for target in "${PING_TARGETS[@]:-"8.8.8.8" "1.1.1.1" "google.com"}"; do
        ((total_targets++))
        
        local ping_result=$(test_ping_target "$target")
        local ping_status=$?
        
        CONNECTIVITY_RESULTS["$target"]="$ping_result"
        
        if [[ $ping_status -eq 0 ]]; then
            ((successful_pings++))
            log_debug "Connectivity to $target: OK"
        else
            failed_targets+=("$target")
            log_warning "Connectivity to $target: FAILED - $ping_result"
            NETWORK_ALERTS["connectivity_$target"]="FAILED"
        fi
    done
    
    # Calcul du pourcentage de réussite
    local success_rate=0
    if [[ $total_targets -gt 0 ]]; then
        success_rate=$((successful_pings * 100 / total_targets))
    fi
    
    NETWORK_METRICS[connectivity_targets]=$total_targets
    NETWORK_METRICS[connectivity_successful]=$successful_pings
    NETWORK_METRICS[connectivity_failed]=${#failed_targets[@]}
    NETWORK_METRICS[connectivity_success_rate]=$success_rate
    
    # Évaluation de la connectivité
    if [[ $success_rate -eq 100 ]]; then
        log_success "Network connectivity: $success_rate% (${successful_pings}/${total_targets})"
        return 0
    elif [[ $success_rate -ge 50 ]]; then
        log_warning "Network connectivity degraded: $success_rate% (${successful_pings}/${total_targets})"
        return 1
    else
        log_critical "Network connectivity critical: $success_rate% (${successful_pings}/${total_targets})"
        return 2
    fi
}

test_ping_target() {
    local target="$1"
    local count="${PING_COUNT:-3}"
    local timeout="${PING_TIMEOUT:-5}"
    
    # Test ping avec statistiques
    local ping_output
    local ping_stats
    
    if command -v ping >/dev/null 2>&1; then
        # Détection si c'est une adresse IPv6
        if [[ "$target" =~ .*:.* ]]; then
            ping_output=$(ping6 -c "$count" -W "$timeout" "$target" 2>&1)
        else
            ping_output=$(ping -c "$count" -W "$timeout" "$target" 2>&1)
        fi
        
        local exit_code=$?
        
        if [[ $exit_code -eq 0 ]]; then
            # Extraction des statistiques
            local packet_loss=$(echo "$ping_output" | grep "packet loss" | awk '{print $6}' | cut -d'%' -f1)
            local avg_time=$(echo "$ping_output" | grep "rtt min/avg/max" | awk -F'/' '{print $5}')
            
            # Stockage des métriques détaillées
            CONNECTIVITY_RESULTS["${target}_packet_loss"]="${packet_loss:-0}"
            CONNECTIVITY_RESULTS["${target}_avg_latency"]="${avg_time:-0}"
            
            # Évaluation de la latence
            if [[ -n "$avg_time" ]]; then
                local latency_int=${avg_time%.*}
                if [[ $latency_int -ge ${NETWORK_LATENCY_CRITICAL:-500} ]]; then
                    log_warning "High latency to $target: ${avg_time}ms"
                    NETWORK_ALERTS["latency_$target"]="HIGH"
                elif [[ $latency_int -ge ${NETWORK_LATENCY_WARNING:-100} ]]; then
                    log_debug "Moderate latency to $target: ${avg_time}ms"
                fi
            fi
            
            # Évaluation de la perte de paquets
            if [[ -n "$packet_loss" ]]; then
                local loss_int=${packet_loss%.*}
                if [[ $loss_int -ge ${PACKET_LOSS_CRITICAL:-5} ]]; then
                    log_warning "High packet loss to $target: ${packet_loss}%"
                    NETWORK_ALERTS["packet_loss_$target"]="HIGH"
                elif [[ $loss_int -ge ${PACKET_LOSS_WARNING:-1} ]]; then
                    log_debug "Moderate packet loss to $target: ${packet_loss}%"
                fi
            fi
            
            echo "OK (latency: ${avg_time:-unknown}ms, loss: ${packet_loss:-0}%)"
            return 0
        else
            echo "FAILED - $(echo "$ping_output" | tail -1)"
            return 1
        fi
    else
        echo "FAILED - ping command not available"
        return 1
    fi
}

# === SURVEILLANCE DES INTERFACES RÉSEAU ===

monitor_network_interfaces() {
    log_debug "Début surveillance des interfaces réseau"
    
    local total_interfaces=0
    local active_interfaces=0
    local error_interfaces=0
    
    # Réinitialisation des données
    INTERFACE_STATUS=()
    
    # Surveillance via ip command (méthode moderne)
    if command -v ip >/dev/null 2>&1; then
        while IFS= read -r line; do
            # Parse: 2: eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc pfifo_fast state UP
            if [[ "$line" =~ ^[0-9]+:\ ([^:]+): ]]; then
                local interface="${BASH_REMATCH[1]}"
                
                # Ignorer l'interface de loopback pour les statistiques
                [[ "$interface" == "lo" ]] && continue
                
                ((total_interfaces++))
                
                # Extraction du statut
                local status="DOWN"
                if [[ "$line" =~ state\ ([A-Z]+) ]]; then
                    status="${BASH_REMATCH[1]}"
                fi
                
                INTERFACE_STATUS["${interface}_status"]="$status"
                
                # Vérification si l'interface est active
                if [[ "$status" == "UP" ]]; then
                    ((active_interfaces++))
                    
                    # Récupération des statistiques détaillées
                    monitor_interface_details "$interface"
                else
                    log_warning "Network interface $interface is $status"
                    NETWORK_ALERTS["interface_$interface"]="$status"
                fi
            fi
        done < <(ip link show)
        
    # Méthode alternative via ifconfig
    elif command -v ifconfig >/dev/null 2>&1; then
        while IFS= read -r interface status; do
            [[ "$interface" == "lo" ]] && continue
            
            ((total_interfaces++))
            INTERFACE_STATUS["${interface}_status"]="$status"
            
            if [[ "$status" =~ UP ]]; then
                ((active_interfaces++))
                monitor_interface_details "$interface"
            else
                ((error_interfaces++))
                log_warning "Network interface $interface is $status"
            fi
        done < <(ifconfig -s | tail -n +2 | awk '{print $1, $2}')
    fi
    
    # Vérification des interfaces configurées mais non présentes
    for configured_interface in "${NETWORK_INTERFACES[@]:-}"; do
        if [[ -z "${INTERFACE_STATUS[${configured_interface}_status]:-}" ]]; then
            log_warning "Configured interface $configured_interface not found"
            NETWORK_ALERTS["missing_$configured_interface"]="NOT_FOUND"
            ((error_interfaces++))
        fi
    done
    
    # Stockage des métriques
    NETWORK_METRICS[total_interfaces]=$total_interfaces
    NETWORK_METRICS[active_interfaces]=$active_interfaces
    NETWORK_METRICS[error_interfaces]=$error_interfaces
    
    # Évaluation globale
    if [[ $error_interfaces -gt 0 ]]; then
        log_warning "Network interfaces monitoring: $error_interfaces interfaces have issues"
        return 1
    elif [[ $active_interfaces -eq 0 ]]; then
        log_critical "No active network interfaces found"
        return 2
    else
        log_success "Network interfaces monitoring: $active_interfaces active interfaces"
        return 0
    fi
}

monitor_interface_details() {
    local interface="$1"
    
    log_debug "Surveillance détaillée interface: $interface"
    
    # Récupération de l'adresse IP
    if command -v ip >/dev/null 2>&1; then
        local ip_addr=$(ip addr show "$interface" | grep "inet " | awk '{print $2}' | cut -d'/' -f1 | head -1)
        INTERFACE_STATUS["${interface}_ip"]="${ip_addr:-none}"
        
        # Statistiques de trafic
        local stats_line=$(ip -s link show "$interface" | grep -A1 "RX:" | tail -1)
        if [[ -n "$stats_line" ]]; then
            local rx_bytes=$(echo "$stats_line" | awk '{print $1}')
            local rx_packets=$(echo "$stats_line" | awk '{print $2}')
            local rx_errors=$(echo "$stats_line" | awk '{print $3}')
            
            INTERFACE_STATUS["${interface}_rx_bytes"]="$rx_bytes"
            INTERFACE_STATUS["${interface}_rx_packets"]="$rx_packets"
            INTERFACE_STATUS["${interface}_rx_errors"]="$rx_errors"
        fi
        
        stats_line=$(ip -s link show "$interface" | grep -A1 "TX:" | tail -1)
        if [[ -n "$stats_line" ]]; then
            local tx_bytes=$(echo "$stats_line" | awk '{print $1}')
            local tx_packets=$(echo "$stats_line" | awk '{print $2}')
            local tx_errors=$(echo "$stats_line" | awk '{print $3}')
            
            INTERFACE_STATUS["${interface}_tx_bytes"]="$tx_bytes"
            INTERFACE_STATUS["${interface}_tx_packets"]="$tx_packets"
            INTERFACE_STATUS["${interface}_tx_errors"]="$tx_errors"
            
            # Alerte sur les erreurs de transmission
            if [[ $tx_errors -gt 0 ]] || [[ $rx_errors -gt 0 ]]; then
                log_warning "Interface $interface has transmission errors (RX: $rx_errors, TX: $tx_errors)"
                NETWORK_ALERTS["errors_$interface"]="TX:$tx_errors,RX:$rx_errors"
            fi
        fi
        
    elif command -v ifconfig >/dev/null 2>&1; then
        # Méthode alternative via ifconfig
        local ifconfig_output=$(ifconfig "$interface" 2>/dev/null)
        
        local ip_addr=$(echo "$ifconfig_output" | grep "inet " | awk '{print $2}' | cut -d':' -f2)
        INTERFACE_STATUS["${interface}_ip"]="${ip_addr:-none}"
        
        # Extraction des statistiques
        local rx_packets=$(echo "$ifconfig_output" | grep "RX packets" | awk '{print $2}' | cut -d':' -f2)
        local tx_packets=$(echo "$ifconfig_output" | grep "TX packets" | awk '{print $2}' | cut -d':' -f2)
        
        INTERFACE_STATUS["${interface}_rx_packets"]="${rx_packets:-0}"
        INTERFACE_STATUS["${interface}_tx_packets"]="${tx_packets:-0}"
    fi
    
    # Test de la passerelle par défaut pour l'interface principale
    if [[ "$interface" =~ ^(eth0|enp|wlan0) ]]; then
        check_default_gateway "$interface"
    fi
}

check_default_gateway() {
    local interface="$1"
    
    # Récupération de la passerelle par défaut
    local gateway
    if command -v ip >/dev/null 2>&1; then
        gateway=$(ip route | grep "default.*$interface" | awk '{print $3}' | head -1)
    elif command -v route >/dev/null 2>&1; then
        gateway=$(route -n | grep "^0.0.0.0.*$interface" | awk '{print $2}' | head -1)
    fi
    
    if [[ -n "$gateway" ]]; then
        INTERFACE_STATUS["${interface}_gateway"]="$gateway"
        
        # Test de ping vers la passerelle
        local gateway_ping=$(test_ping_target "$gateway")
        local ping_status=$?
        
        INTERFACE_STATUS["${interface}_gateway_reachable"]="$([[ $ping_status -eq 0 ]] && echo "yes" || echo "no")"
        
        if [[ $ping_status -ne 0 ]]; then
            log_warning "Gateway $gateway unreachable from interface $interface"
            NETWORK_ALERTS["gateway_$interface"]="UNREACHABLE"
        fi
    else
        INTERFACE_STATUS["${interface}_gateway"]="none"
        log_warning "No default gateway found for interface $interface"
    fi
}

# === SCAN DES PORTS OUVERTS ===

check_open_ports() {
    log_debug "Début scan des ports ouverts"
    
    local total_ports=0
    local listening_ports=0
    local suspicious_ports=0
    
    # Réinitialisation des résultats
    PORT_SCAN_RESULTS=()
    
    # Scan via ss (méthode moderne)
    if command -v ss >/dev/null 2>&1; then
        while IFS= read -r line; do
            # Parse: LISTEN 0 128 *:22 *:*
            if [[ "$line" =~ ^(tcp|udp).*LISTEN.*:([0-9]+) ]]; then
                local protocol="${BASH_REMATCH[1]}"
                local port="${BASH_REMATCH[2]}"
                
                ((total_ports++))
                ((listening_ports++))
                
                PORT_SCAN_RESULTS["${protocol}_${port}"]="LISTEN"
                
                # Identification du processus
                local process_info=$(ss -tlnp | grep ":$port " | awk -F'users:' '{print $2}' | sed 's/[()"]//g' | awk -F',' '{print $1}')
                PORT_SCAN_RESULTS["${protocol}_${port}_process"]="${process_info:-unknown}"
                
                # Vérification des ports suspects
                check_suspicious_port "$port" "$protocol" "$process_info"
            fi
        done < <(ss -tuln)
        
    # Méthode alternative via netstat
    elif command -v netstat >/dev/null 2>&1; then
        while IFS= read -r proto local_addr foreign_addr state pid_program; do
            if [[ "$state" == "LISTEN" && "$local_addr" =~ :([0-9]+)$ ]]; then
                local port="${BASH_REMATCH[1]}"
                
                ((total_ports++))
                ((listening_ports++))
                
                PORT_SCAN_RESULTS["${proto}_${port}"]="LISTEN"
                PORT_SCAN_RESULTS["${proto}_${port}_process"]="${pid_program:-unknown}"
                
                check_suspicious_port "$port" "$proto" "$pid_program"
            fi
        done < <(netstat -tuln | tail -n +3)
    fi
    
    # Scan des ports externes (optionnel et sécurisé)
    if [[ "${ENABLE_EXTERNAL_PORT_SCAN:-false}" == "true" ]]; then
        scan_external_ports
    fi
    
    NETWORK_METRICS[total_listening_ports]=$listening_ports
    NETWORK_METRICS[suspicious_ports]=$suspicious_ports
    
    if [[ $suspicious_ports -gt 0 ]]; then
        log_warning "Port scan completed: $suspicious_ports suspicious ports detected"
        return 1
    else
        log_success "Port scan completed: $listening_ports ports open, none suspicious"
        return 0
    fi
}

check_suspicious_port() {
    local port="$1"
    local protocol="$2"
    local process="$3"
    
    # Ports connus et légitimes
    local known_ports=(
        "22:ssh" "23:telnet" "25:smtp" "53:dns" "80:http" "110:pop3"
        "143:imap" "443:https" "587:smtp" "993:imaps" "995:pop3s"
        "21:ftp" "20:ftp-data" "69:tftp" "123:ntp" "161:snmp"
        "3306:mysql" "5432:postgresql" "6379:redis" "27017:mongodb"
    )
    
    # Vérification si le port est dans la liste des ports connus
    local is_known=false
    for known_port in "${known_ports[@]}"; do
        if [[ "$known_port" =~ ^$port: ]]; then
            is_known=true
            local service_name="${known_port#*:}"
            PORT_SCAN_RESULTS["${protocol}_${port}_service"]="$service_name"
            break
        fi
    done
    
    # Vérification des ports suspects
    local is_suspicious=false
    
    # Ports dans des plages suspectes
    if [[ $port -ge 1024 && $port -le 1030 ]] && ! $is_known; then
        is_suspicious=true
        log_warning "Suspicious port detected: $port ($protocol) - common malware range"
    elif [[ $port -ge 31337 && $port -le 31340 ]]; then
        is_suspicious=true
        log_warning "Suspicious port detected: $port ($protocol) - hacker port range"
    elif [[ $port -ge 6660 && $port -le 6669 ]]; then
        is_suspicious=true
        log_warning "Suspicious port detected: $port ($protocol) - IRC range"
    fi
    
    # Processus suspects
    if [[ -n "$process" ]]; then
        if [[ "$process" =~ (nc|netcat|backdoor|shell|reverse) ]]; then
            is_suspicious=true
            log_critical "Highly suspicious process on port $port: $process"
        fi
    fi
    
    # Ports non-standard pour des services connus
    if [[ "$process" =~ ssh ]] && [[ $port -ne 22 ]]; then
        log_info "SSH running on non-standard port: $port"
        PORT_SCAN_RESULTS["${protocol}_${port}_note"]="ssh_non_standard"
    fi
    
    if $is_suspicious; then
        ((suspicious_ports++))
        PORT_SCAN_RESULTS["${protocol}_${port}_suspicious"]="yes"
        NETWORK_ALERTS["suspicious_port_$port"]="$protocol:$process"
    fi
}

scan_external_ports() {
    log_debug "Scan externe des ports (limité)"
    
    # Scan limité des ports les plus communs pour éviter la détection
    local common_ports=(80 443 22 21 25 53 110 143 993 995)
    local external_ip
    
    # Récupération de l'IP externe
    external_ip=$(curl -s ifconfig.me 2>/dev/null || curl -s ipinfo.io/ip 2>/dev/null)
    
    if [[ -n "$external_ip" ]]; then
        NETWORK_METRICS[external_ip]="$external_ip"
        
        for port in "${common_ports[@]}"; do
            if command -v nc >/dev/null 2>&1; then
                local port_open=$(timeout 3 nc -z "$external_ip" "$port" 2>/dev/null && echo "open" || echo "closed")
                PORT_SCAN_RESULTS["external_${port}"]="$port_open"
                
                if [[ "$port_open" == "open" ]]; then
                    log_debug "External port $port is accessible"
                fi
            fi
        done
    fi
}

# === ANALYSE DU TRAFIC RÉSEAU ===

monitor_network_traffic() {
    log_debug "Début analyse du trafic réseau"
    
    local monitoring_duration="${1:-10}"  # Secondes
    local traffic_data=()
    
    # Collecte des statistiques initiales
    local initial_stats
    declare -A initial_bytes
    declare -A final_bytes
    
    if command -v ip >/dev/null 2>&1; then
        # Capture des statistiques initiales
        while IFS= read -r interface rx_bytes tx_bytes; do
            initial_bytes["${interface}_rx"]="$rx_bytes"
            initial_bytes["${interface}_tx"]="$tx_bytes"
        done < <(get_interface_bytes)
        
        # Attente
        sleep "$monitoring_duration"
        
        # Capture des statistiques finales
        while IFS= read -r interface rx_bytes tx_bytes; do
            final_bytes["${interface}_rx"]="$rx_bytes"
            final_bytes["${interface}_tx"]="$tx_bytes"
        done < <(get_interface_bytes)
        
        # Calcul des débits
        for interface in "${!initial_bytes[@]}"; do
            [[ "$interface" =~ _rx$ ]] || continue
            
            local iface_name="${interface%_rx}"
            local rx_initial="${initial_bytes[${iface_name}_rx]}"
            local tx_initial="${initial_bytes[${iface_name}_tx]}"
            local rx_final="${final_bytes[${iface_name}_rx]}"
            local tx_final="${final_bytes[${iface_name}_tx]}"
            
            if [[ -n "$rx_final" && -n "$tx_final" ]]; then
                local rx_diff=$((rx_final - rx_initial))
                local tx_diff=$((tx_final - tx_initial))
                
                # Calcul en bytes/seconde
                local rx_rate=$((rx_diff / monitoring_duration))
                local tx_rate=$((tx_diff / monitoring_duration))
                
                # Conversion en unités lisibles
                local rx_rate_human=$(bytes_to_human "$rx_rate")
                local tx_rate_human=$(bytes_to_human "$tx_rate")
                
                NETWORK_METRICS["${iface_name}_rx_rate"]="$rx_rate"
                NETWORK_METRICS["${iface_name}_tx_rate"]="$tx_rate"
                NETWORK_METRICS["${iface_name}_rx_rate_human"]="$rx_rate_human/s"
                NETWORK_METRICS["${iface_name}_tx_rate_human"]="$tx_rate_human/s"
                
                log_debug "Interface $iface_name: RX ${rx_rate_human}/s, TX ${tx_rate_human}/s"
                
                # Détection de trafic anormal
                if [[ $rx_rate -gt 104857600 ]] || [[ $tx_rate -gt 104857600 ]]; then  # 100 MB/s
                    log_warning "High network traffic on $iface_name: RX ${rx_rate_human}/s, TX ${tx_rate_human}/s"
                    NETWORK_ALERTS["high_traffic_$iface_name"]="RX:${rx_rate_human}/s,TX:${tx_rate_human}/s"
                fi
            fi
        done
    fi
    
    # Analyse des connexions actives
    analyze_active_connections
    
    log_debug "Analyse du trafic réseau terminée"
}

get_interface_bytes() {
    if command -v ip >/dev/null 2>&1; then
        ip -s link show | awk '
        /^[0-9]+: / { 
            iface = $2; gsub(/:/, "", iface) 
        }
        /RX:/ { 
            getline; rx = $1 
        }
        /TX:/ { 
            getline; tx = $1; 
            if(iface != "lo") print iface, rx, tx 
        }'
    fi
}

bytes_to_human() {
    local bytes="$1"
    local units=("B" "KB" "MB" "GB" "TB")
    local unit=0
    
    while [[ $bytes -ge 1024 && $unit -lt ${#units[@]} ]]; do
        bytes=$((bytes / 1024))
        ((unit++))
    done
    
    echo "${bytes}${units[$unit]}"
}

analyze_active_connections() {
    log_debug "Analyse des connexions actives"
    
    local total_connections=0
    local established_connections=0
    local listening_connections=0
    local foreign_connections=0
    
    if command -v ss >/dev/null 2>&1; then
        # Comptage des connexions par état
        while IFS= read -r state count; do
            case "$state" in
                "ESTAB"|"ESTABLISHED")
                    established_connections="$count"
                    ;;
                "LISTEN")
                    listening_connections="$count"
                    ;;
            esac
            total_connections=$((total_connections + count))
        done < <(ss -tan | tail -n +2 | awk '{print $1}' | sort | uniq -c | awk '{print $2, $1}')
        
        # Analyse des connexions externes
        foreign_connections=$(ss -tan | grep ESTAB | awk '{print $4}' | grep -v "127.0.0.1\|::1" | wc -l)
    fi
    
    NETWORK_METRICS[total_connections]=$total_connections
    NETWORK_METRICS[established_connections]=$established_connections
    NETWORK_METRICS[listening_connections]=$listening_connections
    NETWORK_METRICS[foreign_connections]=$foreign_connections
    
    # Alertes sur le nombre de connexions
    if [[ $total_connections -gt 1000 ]]; then
        log_warning "High number of network connections: $total_connections"
        NETWORK_ALERTS["high_connections"]="$total_connections"
    fi
    
    if [[ $foreign_connections -gt 100 ]]; then
        log_warning "High number of external connections: $foreign_connections"
        NETWORK_ALERTS["high_external_connections"]="$foreign_connections"
    fi
}

# === FONCTION PRINCIPALE DE SURVEILLANCE RÉSEAU ===

run_network_monitoring() {
    log_info "Début du monitoring réseau"
    
    local start_time=$(date +%s.%N)
    
    # Réinitialisation des données
    NETWORK_METRICS=()
    INTERFACE_STATUS=()
    CONNECTIVITY_RESULTS=()
    PORT_SCAN_RESULTS=()
    NETWORK_ALERTS=()
    
    # Exécution des modules de surveillance
    local connectivity_status network_status port_status traffic_status
    
    check_network_connectivity
    connectivity_status=$?
    
    monitor_network_interfaces
    network_status=$?
    
    check_open_ports
    port_status=$?
    
    monitor_network_traffic 5
    traffic_status=$?
    
    # Calcul du temps d'exécution
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc -l 2>/dev/null || echo "0")
    local duration_ms=$(echo "$duration * 1000" | bc -l 2>/dev/null || echo "0")
    
    log_performance "Network_Monitoring" "${duration_ms%.*}" "ms"
    
    # Évaluation globale
    local max_status=$connectivity_status
    [[ $network_status -gt $max_status ]] && max_status=$network_status
    [[ $port_status -gt $max_status ]] && max_status=$port_status
    
    local alert_count=${#NETWORK_ALERTS[@]}
    
    if [[ $max_status -eq 2 ]] || [[ $alert_count -gt 5 ]]; then
        log_critical "Network monitoring completed with critical issues ($alert_count alerts)"
        return 2
    elif [[ $max_status -eq 1 ]] || [[ $alert_count -gt 0 ]]; then
        log_warning "Network monitoring completed with warnings ($alert_count alerts)"
        return 1
    else
        log_success "Network monitoring completed successfully - all network components healthy"
        return 0
    fi
}

# === FONCTIONS D'ACCÈS AUX DONNÉES ===

get_network_metric() {
    local metric_name="$1"
    echo "${NETWORK_METRICS[$metric_name]:-0}"
}

get_interface_status() {
    local interface="$1"
    local property="${2:-status}"
    echo "${INTERFACE_STATUS[${interface}_${property}]:-unknown}"
}

get_connectivity_result() {
    local target="$1"
    echo "${CONNECTIVITY_RESULTS[$target]:-unknown}"
}

get_network_alerts() {
    for alert in "${!NETWORK_ALERTS[@]}"; do
        echo "$alert:${NETWORK_ALERTS[$alert]}"
    done
}

get_port_scan_results() {
    for port in "${!PORT_SCAN_RESULTS[@]}"; do
        echo "$port:${PORT_SCAN_RESULTS[$port]}"
    done
}

# === FONCTIONS DE DIAGNOSTIC RÉSEAU ===

network_diagnostic() {
    log_info "Diagnostic réseau complet"
    
    # Test de résolution DNS
    test_dns_resolution
    
    # Trace route vers des cibles importantes
    test_traceroute
    
    # Vérification des paramètres réseau système
    check_network_configuration
}

test_dns_resolution() {
    log_debug "Test de résolution DNS"
    
    local dns_targets=("google.com" "github.com" "cloudflare.com")
    local successful_resolutions=0
    
    for target in "${dns_targets[@]}"; do
        if command -v nslookup >/dev/null 2>&1; then
            local resolution=$(nslookup "$target" 2>/dev/null | grep "Address:" | tail -1)
            if [[ -n "$resolution" ]]; then
                ((successful_resolutions++))
                log_debug "DNS resolution for $target: OK"
            else
                log_warning "DNS resolution failed for $target"
                NETWORK_ALERTS["dns_$target"]="FAILED"
            fi
        fi
    done
    
    NETWORK_METRICS[dns_resolution_success]=$successful_resolutions
    NETWORK_METRICS[dns_resolution_total]=${#dns_targets[@]}
}

test_traceroute() {
    log_debug "Test traceroute (limité)"
    
    if command -v traceroute >/dev/null 2>&1; then
        local target="8.8.8.8"
        local hops=$(traceroute -m 5 "$target" 2>/dev/null | grep -c "^ *[0-9]")
        
        NETWORK_METRICS[traceroute_hops]="${hops:-0}"
        
        if [[ $hops -eq 0 ]]; then
            log_warning "Traceroute to $target failed - possible network issue"
            NETWORK_ALERTS["traceroute"]="FAILED"
        fi
    fi
}

check_network_configuration() {
    log_debug "Vérification configuration réseau"
    
    # Vérification des serveurs DNS
    if [[ -r /etc/resolv.conf ]]; then
        local dns_servers=$(grep "^nameserver" /etc/resolv.conf | wc -l)
        NETWORK_METRICS[configured_dns_servers]="$dns_servers"
        
        if [[ $dns_servers -eq 0 ]]; then
            log_warning "No DNS servers configured"
            NETWORK_ALERTS["dns_config"]="NO_SERVERS"
        fi
    fi
    
    # Vérification du hostname
    local hostname=$(hostname)
    local fqdn=$(hostname -f 2>/dev/null || echo "unknown")
    
    NETWORK_METRICS[hostname]="$hostname"
    NETWORK_METRICS[fqdn]="$fqdn"
    
    if [[ "$hostname" == "localhost" ]] || [[ "$hostname" == "localhost.localdomain" ]]; then
        log_warning "Hostname not properly configured: $hostname"
        NETWORK_ALERTS["hostname"]="DEFAULT"
    fi
}

# === INITIALISATION ===

# Chargement de la configuration si pas déjà fait
if [[ -z "${PING_TARGETS:-}" ]]; then
    local config_dir="$(dirname "$SCRIPT_DIR")/config"
    [[ -f "$config_dir/settings.conf" ]] && source "$config_dir/settings.conf"
    [[ -f "$config_dir/thresholds.conf" ]] && source "$config_dir/thresholds.conf"
fi

log_debug "Module network_utils.sh chargé"