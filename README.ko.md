<h1 align="center">
  <img src="media/cover-ko.webp" width="100%" alt="Token Bullshit Tracker — Mac에서 보는 토큰 사용량과 남은 한도">
</h1>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip"><strong>다운로드</strong></a> ·
  <a href="#설치">설치</a> ·
  <a href="docs/guide.md">가이드</a> ·
  <a href="docs/measurement.md">계산법</a>
</p>

코딩 에이전트한테 설정 키 이름 하나 바꿔 달라고 했더니 프로젝트를 통째로 다시 짠 듯 당당하게 한도가 깎입니다. 이튿날엔 대대적인 리팩터링을 맡겨도 한도가 꿈쩍을 안 합니다.

요즘 개발자들 사이에서 토큰 사용량이 이렇게 들쭉날쭉한 걸 보니 계량기에도 기분이 있는 것 같다는 얘기가 종종 나옵니다. 저도 꽤 헤비 유저라 자주 그런 생각이 들었습니다. 그래서 로그도 같은 의견인지 확인해 보려고 macOS용 **Token Bullshit Tracker**를 만들었습니다.

이 Mac에 남은 Codex, Claude Code, Gemini의 토큰 수를 각 서비스가 알려 준 한도 사용률과 대조합니다. 한도 1%포인트가 토큰 몇 개어치였는지 시간대별로, 리셋 전후로 비교할 수 있습니다. **Bullshit Index**는 선택한 날짜나 시간대에 한도가 평소보다 얼마나 빨리 닳았는지 5단계 계기판에 표시합니다. **Usage trends**에서는 어떤 모델을 얼마나 더 썼는지 볼 수 있습니다.

*누가 속였는지까지는 모릅니다. 다만 화요일이 어쩐지 비쌌다는 심증에 숫자 하나를 붙여 드립니다.*

![시간대별로 한도 1%p당 처리한 토큰 수를 표시한 막대그래프. 점선은 직전 7일 기준값이고 보라색 세로선은 리셋 시점입니다.](docs/dashboard.png)

<p align="center"><sub>ChatGPT · 주간 한도 · 측정 가능한 24개 시간대 · Codex 예시 데이터 · 한국 시간</sub></p>

## 설치

[**macOS 앱 다운로드**](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip) · [릴리스 노트](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest) · [SHA-256](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip.sha256)

**macOS 12 이상**에서 Apple Silicon과 Intel Mac 모두 같은 ZIP을 씁니다. 압축을 풀고 **Token BS Tracker**를 **응용 프로그램** 폴더로 옮긴 뒤 거기서 실행하세요. 개발 도구는 필요 없습니다.

이전 이름으로 설치했다면 기존 앱과 실행 중인 `tbd` 또는 `tusd`를 먼저 종료하세요. 처음 실행할 때 기존 리셋 기록과 한도 측정값을 옮깁니다. 두 버전을 이미 실행했다면 [업그레이드 안내](docs/guide.md#upgrading)를 확인하세요.

이 앱은 임시 서명(ad hoc)으로 배포하며 Apple 공증을 받지 않았습니다. 처음 실행할 때 macOS가 개발자를 확인할 수 없다고 알리면 출처와 [체크섬](docs/guide.md#verify-the-download)을 확인하세요. 신뢰하는 파일에 한해 [Apple 안내](https://support.apple.com/ko-kr/102445)에 따라 **시스템 설정 → 개인정보 보호 및 보안 → 그래도 열기**를 선택할 수 있습니다.

사이드바에서 서비스를 고른 뒤 **Bullshit Index → Tokens per 1%**를 엽니다. 날짜를 고르고 **Hourly**로 전환하면 시간대별로 볼 수 있습니다. 진행 중인 시간과 한도 기록 사이에서 처리한 토큰만 보려면 **Tokens / 1 pp**의 [Sample 열](docs/guide.md#interpret-the-readings)을 확인하세요.

<details>
<summary><strong>소스에서 직접 빌드하기</strong></summary>

Xcode 명령어 도구를 설치한 뒤 터미널에서 실행하세요.

```sh
git clone https://github.com/nailtheproblem/token-bullshit-tracker.git
cd token-bullshit-tracker
make install
open "$HOME/Applications/Token BS Tracker.app"
```

소스에서 빌드하면 앱은 `~/Applications`에, CLI는 `~/.local/bin/tbt`에 설치됩니다.

</details>

## 터미널 대시보드

소스에서 설치했다면 **`tbt --tui`**를 실행하세요. ZIP으로 받은 앱을 응용 프로그램 폴더로 옮겼다면 앱에 들어 있는 명령을 바로 실행할 수 있습니다.

```sh
"/Applications/Token BS Tracker.app/Contents/MacOS/tbt" --tui
```

**1–6**으로 시간별 사용량, 모델, Bullshit Index, 리셋 기록, 사용 추세, T3 요약을 엽니다. **Tab**으로 서비스를 바꾸고 **?**로 단축키를 확인하세요. **q**로 종료합니다. 대시보드는 네트워크 연결 없이 저장된 한도 기록을 읽고 화면에서 바뀐 행만 다시 그립니다.

텍스트 감시는 `tbt --watch`, CSV 출력은 `tbt`를 사용하세요. `tbt --version`으로 설치 버전을 확인하세요. Codex 속도별 보정은 **1.10.0**부터 지원합니다. `tbt`를 별도로 설치했다면 앱과 함께 업데이트하세요.

[전체 명령어](docs/guide.md#terminal) · [성능 측정](docs/benchmarks.md) · [설치 없이 빌드하기](docs/guide.md#build-from-source) · [삭제하기](docs/guide.md#uninstall)

## Bullshit Index

**Tokens per 1%**는 선택한 날짜나 시간의 전체 토큰 수를 확인된 한도 차감량으로 나눕니다. 아래 예시에서는 한 시간에 토큰 1,200만 개를 처리하면서 한도를 3%p 썼습니다. 1%p당 평균은 400만 개이고, 구간별로 보면 **300만 개, 500만 개, 400만 개**입니다.

![예시 데이터로 본 한도 사용률 8%에서 11%까지의 세 구간](docs/percent-hourly.png)

**All models**에서 한도 사용률이 기록된 두 시점 사이의 로컬 토큰 수를 확인할 수 있습니다. **First**는 시작 부분이 빠졌을 수 있는 구간, **Gap**은 한도 기록이 30분 넘게 비었던 구간입니다. 38%에서 40%로 한 번에 뛰면 합계와 평균만 표시합니다. 한도 기록이 일부만 남으면 기간 평균이 높게 나올 수 있습니다. 서비스가 실제로 한도를 차감한 시점까지는 로그로 알 수 없습니다.

터미널에서는 `tbt --tui`를 실행한 뒤 **3**으로 지수를 엽니다. **d**로 날짜와 시간을 전환하고 **s**로 구간별 수치, **b**로 비교 점수를 확인합니다. CSV 명령은 각각 `tbt --index`, `tbt --index --hourly`, `tbt --index --steps`입니다.

### BS score

평소라면 한도가 **6%p** 정도 닳을 작업에 오늘은 **12%p**가 들었다고 해 보죠. 평소보다 더 쓴 6%p가 오늘 차감량의 절반이니 바늘은 **50점**을 가리킵니다. 평소의 두 배가 닳았다는 뜻입니다. 이걸 속였을 확률이 50%라고 읽으면 산수가 좀 억울하겠죠.

같은 서비스와 한도, 같은 모델을 쓴 지난 28일 기록에서 캐시와 출력 비중이 비슷한 시간을 찾습니다. 계기판 옆에는 실제 차감량과 예상 차감량을 함께 표시합니다. 비교할 기록이 부족하면 **Unrated**로 남겨 둡니다. **0점**은 표본이 충분했고 실제 차감량이 예상 범위를 넘지 않았다는 뜻입니다.

Codex는 평가 기간과 과거 기록 양쪽의 속도를 반영합니다. Standard에서 4%p를 쓰던 작업이라면 [Fast의 기본 제공 한도 배수](https://learn.chatgpt.com/docs/pricing#speed-multipliers)가 2배인 모델에서 예상 차감량은 8%p입니다. **Tokens per 1%**에는 실제 관측값을 그대로 씁니다. 요청한 속도와 실제 적용 속도는 다를 수 있습니다. 속도를 확인할 수 없는 시간은 점수 계산에서 제외합니다.

[계기판 읽는 법](docs/guide.md#bullshit-index) · [산식과 표본 기준](docs/measurement.md#bullshit-index) · [독립 검증 코드](tools/verify_index.py)

![5단계 계기판과 일별 지수, 반올림에 따른 점수 범위, 모델별 기준값](docs/index.png)

<p align="center"><sub>예시 데이터 · 예상 10.90%p, 실제 23.00%p 차감</sub></p>

## 주간·월간 사용량

**Usage trends**에서 지난주나 지난달과 비교해 보세요. 서비스와 모델을 고르고 날짜를 누르면 시간별 사용량까지 나옵니다. 캐시 읽기를 빼고 보면 이전 문맥을 다시 읽는 데 토큰이 얼마나 들었는지도 알 수 있습니다. 진행 중인 기간은 직전 기간의 같은 시점까지 비교합니다. 이미 끝난 달은 일수가 다를 수 있어 총량과 24시간당 사용량을 함께 표시합니다.

[그래프와 CSV 내보내기](docs/guide.md#usage-trends) · [기간 구분과 누락된 기록 처리](docs/measurement.md#calendar-totals)

## 차트 읽는 법

한도 사용률이 38%에서 39%로 오르면 **1%포인트**를 쓴 셈입니다. 앱에서는 이 단위를 **pp**로 씁니다. 막대가 높을수록 1%p당 처리한 토큰 수가 많습니다. 위 화면에서 1월 10일 오전 두 시간만 살펴보겠습니다.

| 시각 | 토큰 수 ÷ 차감량(%p) | 1%p당 토큰 수 |
| --- | ---: | ---: |
| 09:00 | 46,390,991 ÷ 3 | 1,546만 |
| 10:00 | 30,394,082 ÷ 1 | 3,039만 |
| **통합** | **76,785,073 ÷ 4** | **1,920만** |

오전 10시엔 9시보다 토큰을 적게 썼는데도 한도 1%p로 처리한 양은 거의 두 배였습니다. 두 시간을 합쳐 볼 때는 한도 변화를 잴 수 있었던 구간의 토큰 수와 차감량을 각각 더한 뒤 나눕니다. 이 경우엔 **1%p당 약 1,920만 토큰**입니다.

한도 사용률이 그대로인 시간대는 차감량이 0이라 따로 비율을 계산할 수 없습니다. 그래도 한도 기록이 유효하면 그때 쓴 토큰을 합산에 포함합니다.

주황색 막대는 1%p당 토큰 수가 직전 7일 기준보다 적었던 시간대입니다. 쉬는 동안 리셋이 있었다면 두 막대 사이에 보라색 선이 생깁니다. 선을 누르면 리셋 전후를 같은 시간만큼 비교할 수 있습니다.

| 궁금한 점 | 확인할 화면 |
| --- | --- |
| 한도가 절반 남으면 그때부터 덜 닳나? | [Quota analysis](docs/guide.md#quota-analysis)에서 전반과 후반을 비교합니다. 10% 구간별 추세와 1%p씩 변할 때마다 쓴 토큰 수도 나옵니다. |
| 리셋 직후에 유독 빨리 닳았나? | [Reset history](docs/guide.md#compare-resets)에서 총 작업량과 토큰 100만 개당 차감량을 따로 봅니다. Codex 조기 리셋은 [원인을 추정한 근거](docs/guide.md#codex-reset-sources)도 확인할 수 있습니다. |
| 어느 모델을 제일 많이 썼나? | [T3 models](docs/guide.md#model-summary)에서 T3 Code가 저장한 모델별 집계를 봅니다. 중복을 피하려고 실시간 집계와 따로 표시합니다. |

한도는 계정 전체에 적용됩니다. 앱은 이 Mac에 기록된 토큰만 세고 캐시에서 읽은 토큰도 포함합니다. 모델을 바꾸거나 다른 기기에서 작업하면 수치가 달라질 수 있습니다. 한도 갱신 시점과 반올림도 영향을 주니 짧은 막대 하나로 과다 차감을 단정하긴 어렵습니다. [계산식과 제외 기준](docs/measurement.md)을 공개했고 [CSV 검증 방법](docs/measurement.md#verification)도 정리했습니다.

## 지원 서비스

| 서비스 | 측정 범위 |
| --- | --- |
| ChatGPT | T3 Code에서 실행한 세션을 포함해 이 Mac의 Codex 로그에서 토큰 수와 주간·5시간 한도를 읽습니다. 일반 ChatGPT 대화는 집계에서 빠집니다. |
| Claude | 한도 관련 화면은 최근 168시간을 다루고, 한도 수치는 T3 Code가 기록한 이벤트에서 읽습니다. Usage trends에서는 이전 Claude Code 로그도 집계합니다. |
| Gemini | 토큰 수는 T3 Code의 Antigravity 캐시에서 읽고 한도는 로그인한 Antigravity CLI로 조회합니다. |
| Gemini CLI | Gemini CLI 자체 세션에서 토큰 수만 셉니다. |

[데이터 경로와 설정](docs/guide.md#local-data) · [문제 해결](docs/guide.md#troubleshooting)

## 개인정보

앱은 FSEvents로 파일 변경을 감지하고 지난번에 읽은 위치부터 이어서 읽습니다. 프롬프트와 답변, Codex 턴의 원본 식별자는 캐시에 저장하지 않습니다. 속도 정보가 없으면 이 Mac의 T3 요청 설정과 Codex 진단 태그를 읽습니다. `TBT_SPEED_METADATA=off`를 설정하면 [두 보조 기록](docs/guide.md#local-data)을 읽지 않습니다. 과거 기록은 추세 화면을 열 때 집계하고 다음부터는 저장해 둔 인덱스를 재사용합니다. 별도 서버나 사용 통계 수집, 로그인 시 자동 실행 기능은 없습니다.

앱과 `--watch` 모드는 리셋 원인을 추정할 때 Codex 리셋권 잔여 수량과 [Codex Resets](https://codex-resets.com/)의 공개 공지를 조회합니다. 리셋권을 사용하거나 공지 사이트에 사용 기록을 보내는 일은 없습니다. Gemini 한도는 `agy usage --json`으로 조회합니다. [네트워크 설정](docs/guide.md#network-settings)

## 개발

`make test`로 네이티브 차트, 예시 로그, 터미널 조작을 테스트합니다. Python 3가 필요합니다. `make preview`로 예시 스크린샷을 만들고 `make package`로 `build/release/`에 범용 ZIP과 체크섬 파일을 생성합니다.

## 라이선스

[MIT](LICENSE). 함께 배포하는 [yyjson](vendor/yyjson/)에도 [MIT 라이선스](vendor/yyjson/LICENSE)가 적용됩니다. ChatGPT를 표시하는 [OpenAI Blossom](https://openai.com/brand/)의 권리는 OpenAI에 있습니다. OpenAI와 제휴 관계가 없는 독립 프로젝트입니다.
