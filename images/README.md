# VM 이미지 빌드와 실행

이 디렉터리는 공개 원본으로 개발용 VM을 만드는 절차를 관리한다. 배포하는 범위는 템플릿과 실행 코드다. 원본 ISO, VM 디스크, TPM 상태, 키, 계정 설정은 로컬에만 둔다. 기존 Vagrant 예제는 독립적으로 사용할 수 있다.

| 대상 | 준비되는 결과 | 범위 |
| --- | --- | --- |
| QEMU | Ubuntu 26.04 LTS QCOW2와 SHA-256 | arm64와 amd64, 인스턴스마다 별도 쓰기 디스크 |
| Lima | 같은 아키텍처의 QCOW2를 지정한 YAML | QEMU 드라이버, 호스트 디렉터리 공유 없음 |
| VirtualBox | amd64 VDI와 NoCloud 초기 설정 ISO | x86-64 호스트에서 VM을 직접 만들고 두 매체 연결 |
| Colima | 자체 프로필과 기본 이미지 | 컨테이너 환경은 Colima에서 관리 |
| Windows 11 ARM64 | Apple Silicon용 대화형 설치 VM | 공식 ISO와 라이선스가 필요하며 설치된 VM은 로컬에 보관 |

디스크 형식을 바꿔도 게스트 CPU 아키텍처는 유지된다. 같은 CPU에서는 HVF 또는 사용 가능한 KVM을 쓰고 나머지는 QEMU TCG로 실행한다. 에뮬레이션은 빌드의 SSH 대기 한도 12분을 넘길 수 있다.

## Linux 기본 이미지

저장소 루트에서 Bash로 실행한다. Packer 1.16.3 이상 2 미만, QEMU 시스템 에뮬레이터와 qemu-img, OpenSSH, shasum이 필요하다. macOS에서는 Homebrew QEMU와 hdiutil을 사용한다. Ubuntu 호스트에는 qemu-system-x86, qemu-system-arm, qemu-utils, genisoimage, qemu-efi-aarch64, openssh-client, libdigest-sha-perl을 준비한다. ARM 펌웨어가 기본 경로와 다르면 ARM_CODE와 ARM_VARS에 절대 경로를 지정한다.

```bash
bash images/build.sh validate arm64
bash images/build.sh build arm64
```

AMD64용은 두 명령의 arm64를 amd64로 바꾼다. [Ubuntu 공식 원본](https://cloud-images.ubuntu.com/releases/26.04/release-20261212/)의 날짜와 두 SHA-256, [Packer QEMU 플러그인](https://developer.hashicorp.com/packer/integrations/hashicorp/qemu/latest/components/builder/qemu) 버전은 [linux.pkr.hcl](linux.pkr.hcl)에 고정한다. 갱신할 때는 날짜와 두 해시를 함께 대조한다. 빌드는 네트워크로 이미지와 플러그인을 내려받는다.

외부 통신이 제한된 게스트는 부팅 중 네트워크 대기로 SSH 로그인이 약 2분간 지연될 수 있다. 빌드 중에는 일회용 SSH 키와 NoCloud 설정을 사용한다. 게스트 안에서 빌드 키와 SSH 호스트 키를 제거하고 cloud-init과 machine-id를 초기화한 뒤 종료한다. qemu-img 검사와 SHA256SUMS 작성이 끝난 디스크만 사용한다. 기존 출력 폴더가 있으면 빌드를 중단한다. 실패한 빌드의 폴더도 확인해 별도로 옮긴다. 실행용 오버레이가 참조하는 원본은 이동하거나 바꾸지 않는다. 저장된 해시는 로컬 손상 검사에 쓰며 외부 파일의 출처를 보증하지 않는다.

## QEMU와 VirtualBox

아래 예시는 로컬의 Ed25519 공개키 파일을 사용한다. 개인키는 호스트에 둔다. 실행할 때마다 새 이름을 사용한다. 이름은 영문 소문자로 시작하고 소문자, 숫자, 하이픈을 합해 31자까지 허용한다. 마지막 문자는 영문자나 숫자로 지정한다.

```bash
bash images/launch.sh qemu arm64 lab1 "$HOME/.ssh/id_ed25519.pub"
```

새 터미널에서 `ssh -o HostKeyAlias=lab1 -p 2222 ubuntu@127.0.0.1`로 접속한다. 포트는 PORT로 변경할 수 있다. 로컬 루프백만 포워딩하며 게스트의 외부 통신은 제한한다. `cloud-init status --wait`와 `cat /usr/local/share/sb-vm-images/base`로 초기화와 아키텍처를 확인한다. 게스트에서 정상 종료한다. 이 실행기는 새 인스턴스 생성용이며 작업물은 `images/.work/lab1/`에 남는다.

```bash
bash images/build.sh build amd64
bash images/launch.sh vdi amd64 lab2 "$HOME/.ssh/id_ed25519.pub"
```

VirtualBox에서 Ubuntu 64비트 VM을 BIOS, SATA, NAT로 만든다. 자동 설치는 건너뛰고 `images/.work/lab2/disk.vdi`를 하드 디스크로, 같은 폴더의 `seed.iso`를 광학 드라이브에 연결한다. NAT 규칙에서 호스트 127.0.0.1의 빈 포트를 게스트 TCP 22로 전달한다. 부팅 후 위와 같이 새 별칭과 지정한 포트로 확인한다. 기본 NAT는 외부 통신이 가능하다. Vagrant box 패키징은 이 변환에 포함되지 않는다.

## Lima와 Colima

```bash
bash images/launch.sh lima arm64 lab3
limactl shell lab3 cat /usr/local/share/sb-vm-images/base
limactl stop lab3
```

Lima는 자체 SSH 키와 사용자 초기화를 관리한다. 사용하지 않은 Lima 이름을 선택한다. [Lima](https://lima-vm.io/docs/)로 일반 VM을 실행하고, 컨테이너 개발에는 [Colima](https://github.com/abiosoft/colima)의 기본 이미지와 별도 프로필을 사용한다. 예를 들어 `colima start --profile lab`은 자체 환경을 생성한다. 이 명령은 위 QCOW2를 가져오지 않는다.

## Windows 11 ARM64

Apple Silicon Mac에서 Homebrew QEMU와 swtpm을 준비한다. [Microsoft 다운로드](https://www.microsoft.com/software-download/windows11arm64)에서 받은 ISO의 절대 경로와 해당 언어·버전의 공식 SHA-256을 다음 두 변수에 지정한다.

```bash
bash images/windows.sh install "$WINDOWS_ISO" "$WINDOWS_SHA256"
```

설치 화면에서 직접 약관과 정품 인증을 처리한다. 4 vCPU, 메모리 8 GiB, 가상 디스크 80 GiB, UEFI, 소프트웨어 TPM 2.0, 사용자 모드 네트워크를 사용한다. Windows 버전에 따른 펌웨어 호환성과 USB 네트워크 드라이버는 설치 시 확인해야 한다. 설치를 마치고 종료한 뒤에는 `bash images/windows.sh start`로 디스크에서 부팅한다. 기존 VM에 install을 다시 쓰면 설치 매체가 다시 연결되므로 재설치 시 데이터 손실에 주의한다.

`~/Virtual Machines/sb-windows-arm64/`에 디스크와 UEFI 변수, TPM 상태가 함께 있다. VM을 정상 종료한 뒤 폴더 전체를 함께 보호하고 복구 키는 별도로 보관한다. 잠금 오류가 나면 해당 VM과 TPM이 종료된 상태인지 먼저 확인한다.

## 검증 범위

[GitHub Actions](../.github/workflows/images.yml)는 변경 시 ShellCheck, Packer 형식과 두 CPU 설정을 검사한다. 수동 실행은 AMD64 빌드 후 새 키와 오버레이로 부팅해 SSH 로그인, 인스턴스 ID, 빌드 표식, 인증 키 개수, 원본 해시까지 확인한다. Windows 설치, Lima 부팅, VirtualBox 부팅은 각 대상에서 따로 확인한다. CI에서 이미지나 키를 게시하지 않는다.
