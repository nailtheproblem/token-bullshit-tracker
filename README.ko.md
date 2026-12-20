<h1 align="center">
  <img src="media/cover-ko.webp" width="100%" alt="Token usage shitting detector — Mac에서 보는 토큰 사용량과 남은 한도">
</h1>

<p align="center">
  <a href="README.md">English</a> &nbsp;·&nbsp;
  <a href="#설치"><strong>설치</strong></a> &nbsp;·&nbsp;
  <a href="#차트-읽는-법">차트</a> &nbsp;·&nbsp;
  <a href="docs/guide.md">가이드</a> &nbsp;·&nbsp;
  <a href="docs/measurement.md">계산법</a>
</p>

어떤 날은 한도 1%로 레거시를 다 걷어낼 수 있을 것 같습니다. 또 어떤 날은 **“정확히 짚으셨습니다. 바로 수정하겠습니다.”** 한마디에 1%가 날아간 기분이고요.

요즘 개발자들 사이에서 비슷한 일을 해도 토큰 사용량이 하루는 확 뛰고 다음 날은 뚝 떨어지는 것 같다는 얘기가 자주 나옵니다. 저도 코딩 에이전트 헤비 유저라 한도가 훅 닳을 때마다 같은 생각이 들었습니다. 내가 오늘 토큰을 그렇게 많이 썼나?

진짜 그런지 확인하려고 **Token usage shitting detector**를 만들었습니다. Codex, Claude Code, Gemini가 이 Mac에 남긴 기록을 각 서비스의 한도 사용률과 대조해 시간대별로 한도 1%p당 몇 토큰을 썼는지 계산합니다.

*이름은 심증으로 지었습니다. 그래프는 로그로 그립니다.*

![시간대별로 한도 1%p당 처리한 토큰 수를 표시한 막대그래프. 점선은 직전 7일 기준값이고 보라색 세로선은 리셋 시점입니다.](docs/dashboard.png)

<p align="center"><sub>ChatGPT · 주간 한도 · 측정 가능한 24개 시간대 · Codex 예시 데이터 · 한국 시간</sub></p>

## 설치

**macOS 12 이상**과 Xcode 명령어 도구가 필요합니다.

```sh
git clone https://github.com/nailtheproblem/token-usage-shitting-detector.git
cd token-usage-shitting-detector
make install
open "$HOME/Applications/Token usage shitting detector.app"
```

사이드바에서 서비스를 고른 뒤 **Tokens / 1 pp**를 엽니다. 기록이 있으면 **Weekly**와 **5 hours** 중에서 한도를 고를 수 있습니다. 그래프가 비어 있다면 **Rates only**를 끄고 [Sample 열](docs/guide.md#interpret-the-readings)을 확인하세요.

<details>
<summary><strong>터미널에서 사용하기</strong></summary>

앱과 CLI는 같은 로컬 캐시를 쓰니 둘 중 하나만 실행해도 됩니다. 아래 세 줄은 차례로 Claude 5시간 한도 조회, Codex 시간별 기록 내보내기, Codex 실시간 감시 명령입니다. 감시는 <kbd>Control</kbd> + <kbd>C</kbd>로 멈춥니다.

```sh
~/.local/bin/tusd --claude --5h
~/.local/bin/tusd --csv > hours.csv
~/.local/bin/tusd --watch
```

[전체 명령어](docs/guide.md#terminal) · [설치 없이 빌드하기](docs/guide.md#install) · [삭제하기](docs/guide.md#uninstall)

</details>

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
| Claude | 최근 168시간 동안의 Claude Code 메시지에서 토큰 수를 셉니다. 한도는 T3 Code가 기록한 한도 이벤트가 있어야 표시됩니다. |
| Gemini | 토큰 수는 T3 Code의 Antigravity 캐시에서 읽고 한도는 로그인한 Antigravity CLI로 조회합니다. |
| Gemini CLI | Gemini CLI 자체 세션에서 토큰 수만 셉니다. |

[데이터 경로와 설정](docs/guide.md#local-data) · [문제 해결](docs/guide.md#troubleshooting)

## 개인정보

앱은 FSEvents로 파일 변경을 감지하고 지난번에 읽은 위치부터 이어서 읽습니다. 프롬프트와 답변은 캐시에 저장하지 않습니다. 별도 서버나 사용 통계 수집, 로그인 시 자동 실행 기능은 없습니다.

앱과 터미널 감시 도구는 리셋 원인을 추정할 때 Codex 리셋권 잔여 수량과 [Codex Resets](https://codex-resets.com/)의 공개 공지를 조회합니다. 리셋권을 사용하거나 공지 사이트에 사용 기록을 보내는 일은 없습니다. Gemini 한도는 `agy usage --json`으로 조회합니다. [네트워크 설정](docs/guide.md#network-settings)

## 개발

`make test`로 네이티브 차트와 예시 로그를 테스트합니다. Python 3가 필요합니다. `make preview`를 실행하면 예시 데이터로 스크린샷을 만듭니다.

## 라이선스

[MIT](LICENSE). ChatGPT를 표시하는 [OpenAI Blossom](https://openai.com/brand/)의 권리는 OpenAI에 있습니다. OpenAI와 제휴 관계가 없는 독립 프로젝트입니다.
