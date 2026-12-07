#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TEMP_DIR}"' EXIT

TEMPLATES_DIR="${REPO_ROOT}/server/templates"
SCRIPT_NAME="client/tests/render-configs.tests.sh"
OS_ID="test"
OS_VERSION_ID="1"

# shellcheck source=server/scripts/load-config.sh
source "${REPO_ROOT}/server/scripts/load-config.sh"
load_project_config "${REPO_ROOT}"

# shellcheck source=server/scripts/install-common.sh
source "${REPO_ROOT}/server/scripts/install-common.sh"

public_ip="203.0.113.10"
public_ipv6="2001:db8::10"
xray_port="443"
xray_uuid="11111111-1111-4111-8111-111111111111"
reality_server_name="www.cloudflare.com"
reality_fingerprint="chrome"
reality_public_key="test-public-key"
reality_short_id="0123456789abcdef"
subscription_port="8443"
sub_token="test-token"
CLASH_PROXY_NAME="Test node & IPv4"

[[ "$(SUBSCRIPTION_NAME='My VPS' subscription_name_metadata | cut -f4)" == 'My%20VPS.yaml' ]]

subscription_file="${TEMP_DIR}/test-token.yaml"
write_subscription_yaml "${subscription_file}"
validate_subscription_yaml "${subscription_file}"
bash "${REPO_ROOT}/client/validate-subscription.sh" "${subscription_file}"

provider_file="${TEMP_DIR}/test-token-provider.yaml"
write_proxy_provider_yaml "${provider_file}"
validate_proxy_provider_yaml "${provider_file}"

shadowrocket_file="${TEMP_DIR}/test-token-shadowrocket.txt"
write_shadowrocket_subscription "${shadowrocket_file}"

grep -Fq "server: '203.0.113.10'" "${subscription_file}"
grep -Fq "server: '2001:db8::10'" "${subscription_file}"
grep -Fq "IP-CIDR6,${public_ipv6}/128,DIRECT,no-resolve" "${subscription_file}"
grep -Eq '^proxies:' "${provider_file}"
grep -Eq 'type: vless' "${provider_file}"
[[ "$(grep -c 'type: vless' "${provider_file}")" -eq 2 ]]
grep -Fq "server: '2001:db8::10'" "${provider_file}"
! grep -Eq '^proxy-groups:' "${provider_file}"
! grep -Eq '^rules:' "${provider_file}"
[[ "$(sslip_domain_for_address "${public_ipv6}")" == "2001-db8--10.sslip.io" ]]

public_ipv6=""
ipv4_only_subscription_file="${TEMP_DIR}/ipv4-only.yaml"
ipv4_only_provider_file="${TEMP_DIR}/ipv4-only-provider.yaml"
write_subscription_yaml "${ipv4_only_subscription_file}"
validate_subscription_yaml "${ipv4_only_subscription_file}"
write_proxy_provider_yaml "${ipv4_only_provider_file}"
validate_proxy_provider_yaml "${ipv4_only_provider_file}"
ipv4_only_shadowrocket_file="${TEMP_DIR}/ipv4-only-shadowrocket.txt"
write_shadowrocket_subscription "${ipv4_only_shadowrocket_file}"
[[ "$(grep -c 'type: vless' "${ipv4_only_provider_file}")" -eq 1 ]]
! grep -Fq 'IP-CIDR6,' "${ipv4_only_subscription_file}"
public_ipv6="2001:db8::10"

python3 - "${shadowrocket_file}" "${ipv4_only_shadowrocket_file}" <<'PY'
import base64
from pathlib import Path
import sys
from urllib.parse import parse_qs, urlsplit

dual_stack, ipv4_only = [
    base64.b64decode(Path(path).read_bytes().strip(), validate=True).decode().splitlines()
    for path in sys.argv[1:]
]
assert len(dual_stack) == 2, 'Dual-stack subscription must contain two nodes'
assert ipv4_only == dual_stack[:1], 'IPv4-only subscription must contain only the IPv4 node'
for link, expected_host, expected_name in zip(
    dual_stack,
    ('203.0.113.10', '[2001:db8::10]'),
    ('Test node & IPv4', 'Test node & IPv4-ipv6'),
):
    url = urlsplit(link)
    assert url.scheme == 'vless', 'Shadowrocket subscription must use VLESS links'
    authority = base64.urlsafe_b64decode(url.netloc + '=' * (-len(url.netloc) % 4)).decode()
    assert authority == f':11111111-1111-4111-8111-111111111111@{expected_host}:443'
    assert parse_qs(url.query, strict_parsing=True) == {
        'remarks': [expected_name],
        'tls': ['1'],
        'xtls': ['2'],
        'udp': ['3'],
        'peer': ['www.cloudflare.com'],
        'pbk': ['test-public-key'],
        'sid': ['0123456789abcdef'],
        'fingerprint': ['Chrome140'],
    }
PY

RENDER_PUBLIC_IP="${public_ip}" \
RENDER_PUBLIC_IPV6="${public_ipv6}" \
RENDER_XRAY_PORT="${xray_port}" \
RENDER_XRAY_UUID="${xray_uuid}" \
RENDER_REALITY_PUBLIC_KEY="${reality_public_key}" \
RENDER_REALITY_SHORT_ID="${reality_short_id}" \
RENDER_REALITY_SERVER_NAME="${reality_server_name}" \
RENDER_SUB_TOKEN="${sub_token}" \
RENDER_PROVIDER_URL="https://${public_ip}.sslip.io:${subscription_port}/${sub_token}-provider.yaml" \
RENDER_OUTPUT_DIR="${TEMP_DIR}/rendered" \
bash "${REPO_ROOT}/client/render-client-configs.sh"

bash "${REPO_ROOT}/client/validate-subscription.sh" "${TEMP_DIR}/rendered/clash-verge-check.yaml"
[[ -f "${TEMP_DIR}/rendered/mihomo-provider.yaml" ]]
[[ ! -f "${TEMP_DIR}/rendered/custom-routing-rules.yaml" ]]
grep -Fq '# __USER_RULES__' "${TEMP_DIR}/rendered/mihomo-provider.yaml"
grep -Fq "${sub_token}-provider.yaml" "${TEMP_DIR}/rendered/mihomo-provider.yaml"
grep -Fq 'name: PROXY' "${TEMP_DIR}/rendered/mihomo-provider.yaml"
grep -Fq "server: '${public_ipv6}'" "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq "IP-CIDR6,${public_ipv6}/128,DIRECT,no-resolve" "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq "IP-CIDR6,${public_ipv6}/128,DIRECT,no-resolve" "${TEMP_DIR}/rendered/mihomo-provider.yaml"
for profile in "${subscription_file}" "${provider_file}" \
    "${ipv4_only_subscription_file}" "${ipv4_only_provider_file}" \
    "${TEMP_DIR}/rendered/clash-verge.yaml" "${TEMP_DIR}/rendered/clash-verge-check.yaml" \
    "${REPO_ROOT}/client/active-config/clash-verge.yaml" \
    "${REPO_ROOT}/client/active-config/clash-verge-check.yaml"; do
    awk '
        /type: vless/ { nodes++ }
        /support-x25519mlkem768: true/ { supported++ }
        END { exit !(nodes && supported == nodes) }
    ' "${profile}" || exit 1
done
grep -Fq 'DOMAIN-SUFFIX,apps.apple.com,DIRECT' "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq 'DOMAIN-SUFFIX,itunes.apple.com,DIRECT' "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq 'DOMAIN-SUFFIX,mail.me.com,DIRECT' "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq 'DOMAIN-SUFFIX,mail.icloud.com.cn,DIRECT' "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq 'DOMAIN-SUFFIX,mzstatic.com,DIRECT' "${TEMP_DIR}/rendered/clash-verge-check.yaml"
grep -Fq 'DOMAIN-SUFFIX,devstreaming-cdn.apple.com,DIRECT' "${TEMP_DIR}/rendered/clash-verge-check.yaml"
! grep -Fq 'push2his.eastmoney.com' "${TEMP_DIR}/rendered/clash-verge-check.yaml"

for profile in "${subscription_file}" \
    "${TEMP_DIR}/rendered/clash-verge.yaml" \
    "${TEMP_DIR}/rendered/clash-verge-check.yaml" \
    "${TEMP_DIR}/rendered/mihomo-provider.yaml"; do
    for domain in apple.com apple.com.cn itunes.com icloud.com icloud.com.cn icloud-content.com \
        apple-cloudkit.com apple-livephotoskit.com apple-dns.net apzones.com \
        10086.cn chinamobile.com cmpassport.com 10010.com 10010.cn \
        wosms.cn 189.cn id6.me 10099.com.cn \
        dianping.com dpfile.com meituan.com meituan.net sankuai.com \
        amap.com autonavi.com gaode.com oray.com oray.net orayimg.com \
        uuyc.163.com netease.com todesk.com todesk.cn dingtalk.com feishu.cn \
        feishucdn.com fei-shu.cn feishu-3rd-party-services.com feishukacdn.com \
        feishuoffice.cn feishuoffice.com feishuhuiyi.cn feishuhuiyi.com \
        feishumeetings.cn feishuvc.cn getfeishu.cn getfeishu.com lackvc.cn \
        larkoffice.com larkofficecdn.com larkofficeimg.com larkofficepkg.com \
        securityfeishu.cn securityfs.cn wps.cn kdocs.cn qq.com qpic.cn baidupcs.com alipan.com \
        quark.cn xunlei.com jianguoyun.com 115.com jd.com pddpic.com ele.me \
        didichuxing.com ctrip.com qunar.com iqiyi.com youku.com kuaishou.com \
        kugou.com kuwo.cn lkcoffee.com luckincoffeecdn.com yyds.co \
        cotticoffee.com cotti.com cdn-product-prod.yummy.tech heytea.com \
        chagee.com mxbc.com mxbc.net naixuecha.com starbucks.com.cn \
        kfc.com.cn pizzahut.com.cn yumchina.com 4008-517-517.cn mcd.cn \
        mcdchina.net mcdonalds.com.cn npmjs.com npmjs.org captcha-delivery.com \
        mihoyo.com mhystatic.com miyoushe.com yuanshen.com bh3.com bhsr.com \
        juequling.com hoyoverse.com hoyolab.com genshinimpact.com \
        ninebot.com segway-ninebot.com niu.com niucache.com yadea.com.cn \
        aimatech.com tailg.com.cn tailgvip.com luyuan.cn xinri.com \
        byd.com bydauto.com.cn tengshiauto.com yangwangauto.com fangchengbao.com \
        nio.com nio.cn onvo.cn firefly.com.cn xiaopeng.com lixiang.com ampmake.com \
        zeekrlife.com geely.com xiaomiev.com mi-img.com mifile.cn hima.auto \
        leapmotor.com leapmotor.cn huaweicloud.com myhuaweicloud.com hc-cdn.com \
        hc-cdn.cn cloud.tencent.com cloud.tencent.cn qcloud.com tencentcloudapi.com \
        qcloudimg.com portal.volccdn.com res.volccdn.com jdcloud.com img1.jcloudcs.com \
        ctyun.cn ctyunapi.cn ecloud.10086.cn cmecloud.cn cucloud.cn ksyun.com \
        ucloud.cn qingcloud.com qiniu.com qiniuapi.com qiniup.com static-file.qiniu.io \
        aliyun.com aliyuncs.com alibabacloud.com baidubce.com bcebos.com \
        volcengine.com volces.com snssdk.com amemv.com douyin.com douyincdn.com douyinpic.com \
        lf3-static.bytednsdoc.com v5-dy-o-abtest.zjcdn.com ixiguavideo.com \
        douyinstatic.com amemv.cn amemv.net douyinfe.com douyinliving.com \
        douyinvod.com idouyinliving.com idouyinpic.com idouyinstatic.com \
        idouyinvod.com iesdouyin.com iesdouyin.net duoshan.com weibo.com \
        weibo.cn weibocdn.com sinaimg.cn sinaimg.com sinajs.cn login.sina.com.cn \
        t.cn zhihu.com zhimg.com vzuu.com douban.com doubanio.com okjike.com \
        ruguoapp.com jellow.site static.codefuture.top xiaohongshu.com xhsrcdn.com \
        xhscdn.com xhscdn.net xhslink.com kuaishou.cn ksapisrv.com \
        kuaishouapps.com kspkg.com kwaicdn.com kwimgs.com yximgs.com \
        wechat.com bilibili.com bilivideo.com hdslb.com; do
        grep -Fq "DOMAIN-SUFFIX,${domain},DIRECT" "${profile}"
    done
    for domain in starbucks.com mcdonalds.com yummy.tech cloudflare.com datadome.co \
        akamaized.net myqcloud.com amazonaws.com qiniudn.com ksyuncs.com \
        tiktok.com tiktokv.com rednote.com ibytedtos.com bytednsdoc.com zjcdn.com; do
        ! grep -Fq "DOMAIN-SUFFIX,${domain},DIRECT" "${profile}"
    done
    [[ "$(grep -F 'DOMAIN-SUFFIX,' "${profile}" | sort | uniq -d | wc -l)" -eq 0 ]]
    grep -Fq 'PROCESS-NAME,Homebrew,DIRECT' "${profile}"
    for domain in formulae.brew.sh ghcr.io pkg-containers.githubusercontent.com; do
        grep -Fq "DOMAIN-SUFFIX,${domain},DIRECT" "${profile}"
    done
    for domain in edu.hk edu.mo hku.hk eduhk.hk ust.hk hkapa.edu hkac.edu hksyu.edu umac.mo; do
        grep -Fq "DOMAIN-SUFFIX,${domain},DIRECT" "${profile}"
    done
    awk '
        /DOMAIN-SUFFIX,pkg-containers.githubusercontent.com,DIRECT/ { homebrew = NR }
        /DOMAIN-SUFFIX,githubusercontent.com,PROXY/ { githubusercontent = NR }
        /DOMAIN-SUFFIX,github.com,PROXY/ { github = NR }
        /DOMAIN-SUFFIX,openai.com,PROXY/ { openai = NR }
        /GEOSITE,cn,DIRECT/ { domestic = NR }
        /DOMAIN-SUFFIX,edu.mo,DIRECT/ { macao_education = NR }
        /DOMAIN-SUFFIX,edu.hk,DIRECT/ { hong_kong_education = NR }
        /DOMAIN-SUFFIX,.*,DIRECT/ { last_direct = NR }
        /GEOIP,CN,DIRECT,no-resolve/ { china_ip = NR }
        /MATCH,PROXY/ { fallback = NR }
        END { exit !(homebrew && githubusercontent && homebrew < githubusercontent &&
            github && openai && github < domestic && openai < domestic &&
            macao_education && hong_kong_education && macao_education < fallback && hong_kong_education < fallback &&
            last_direct < domestic && domestic < china_ip && china_ip < fallback) }
    ' "${profile}"
done

echo "Validated subscription, proxy provider, and Mihomo template generation."
