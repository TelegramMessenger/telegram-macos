enum AACFixtures {
    static let all: [(rate: Int, channels: Int, packets: [String])] = [
        (44_100, 2, [
            "IShNf/4cfpKSSEHQWCJCOVzue2TLu41K53V3RpUqAqYqmrJSmWpqp5XV9XvaeW7KqmmmmLsjGAOFYETky6YScqeA6JevvI1dI0jVMJ6b0BYCEAcqojkVSAgu4bIiIJ6ou4" +
                "BlWESVg6jgj1REBMVU1w7pJKQ5EehCZk8VPbJl3calTHMpur4lQH/6l/Obc/TAAAOoJ6RhpgNeL6IoookIBFFFFFEececEC5Fciw9D/fsUKUS5BPBPOP1efVq1atQAAAAA" +
                "A4A=",
            "IUlssPl8vl3BdWR5sjiVkuX/P47/p/pwr9//T/Hz/T/m1fj/t+PH8f7aq/5//D75+3+L62ERqWZY2Xtbh8LImpEOK3agvEdRjiSXk+WxoQj5/T/KSl01K4gJ7lLxgVnXka" +
                "rT7OJOt+O2rusGoE4FtA1bEqXTHU1VWwCBnVIEtWulFiZiaYpLr9Ix10V32q8tnfjhQWR5sjzZHmyPLn8HP+v/ev3/9P8d8c/9P/Kvx/2/EnP+v/W/5//D78br/p/87Df6" +
                "2KUUuBhtSJ2pdoYymdgHODVyiBdZYAAMi7qO8IS4t1gVlOc/EBwTTAACb6Kim7cYwOA=",
            "IXhP//88/nmMTTELGc/p4e3XtV2ozh6/j/PFXvjtCgVb4YYO5bsz+M0CdF9XNkS0AeO0x55nhNUn1LwY5Mi9MVKYcsbMLKovSzhocLoZkp3LWqJW0wqSspTaa1dOWNsCG/" +
                "BRvw3Tw6UImZz+nh7de1XajOFTnir/Pz/ohQAAAAA4xlX4fcAAAG39mQAAAAAAAADg",
            "IRhP//+8/mIMTnCLBX+vv/jy3bje5x3xn8fuSrKqUCGzMIIOW5jomI1peYOvkxKQZ+V1YHZHk0NKQPSZLocb8NeG7Xbufjb8YTli0PqjHX6YofK8Nt4tTej9MaCumCHa1W" +
                "K6DVM2TZbGOYPThEwr/X3/x5btxvc474yYTn8/6KqUAQAAAAFmwAAALvyvfeYAAAAAAAAA4A==",
        ]),
        (32_000, 1, [
            "ATpYqUiaIlWChGep4nWTV8KrjXrW+fN1TSpUVGSrFXkoNu4nKsSyU0VLBXj/HpeDq6dy7KFK+rb1vW9A2l23EPBg3pi6cS76E/OQnA0pNCOltF/+Y1+pWz6quhnAymWK5F" +
                "GJK+DcbBtoQAwN1KKUci6RHZZQRcb3sRQlrmwbjew/o3DtBgDEcZZEB3ahg/xBHdOTBmrrwMxBXlYsHco0B9/IdJQRh8afIDupGMh/3iCWN8ec0+/CUhZg/+HSI8bT8aem" +
                "uZJmjj0xBAqjUEPYYw/HIFRiA8sAXviAHUDOTbAwILAHDtlpdXbSIB66MBSMH3g7zlZ8wYyoJLB76BOqMxJNQMRrD31Af/EiEYfGEHyN3pyyq9BHy9bvUEAFvAc=",
            "AUKc2spC6ss4KdWWcFOrTNKUc/rv7ffVUrTfjrp+n6gHz1w/T9QD382+fprYA3+tl5wbJQNl7W5nwsTJEqHl+aWBajGInL1hjM0pur+1pS9Tuhww1VytG3xuYfujSL6Gib" +
                "pPBRUAyZXqwTQcvOYrzuIlkGSp61Xv6xJ+eE3rYZIbD2cUbBKWWyejZSnusgMvFrDou22wgq8ME5ULgTZM8k4cu4QElYfaf4TFwAaGc7RuDXdmZf1Cksz/u7HM42TE8FUp" +
                "4a0bmq5wpiG20LKtvj12J5jKFos5bDCBRNaqAUlSW4VoMjCjYtcYuRzARUnkMHhDXWKtxCoWOXhX8RFCrZw2ypPnGOFk4PHIzx0v28n2X6KMxuDrOA==",
            "AJ74rMjqCPH//T/+3ruS/PHOnU7vL9c9dZx3xyq1Si8uiqvFgn/v//9/+R/3//+//ItORiTxRUrCw5l3AxfGjtPWslSuSFW8eox+xtN1dC9QurAq72goIIPxsOfkyL08lK" +
                "YcscrD6fX22r0s4aHC6GZKdy1q0JW0wqSs302muFfjljbzof98XNvw3PbkOmF9Gfz3ySU8cpXVhyn3Riw36cEtNZWd9kIuV+l3gimxdao/pt//Liju83p0cP2u3XvpyQVt" +
                "VSmShOcqx+VHWuvnoDUuTvLRoNEG7vw=",
            "ANY4rMjpCPH/7v/+f+v/bx+PuynRv49R+n3rLqSqXipKKlRQBD6L+ZyfxU+SJD/f//7/8h/v//9//gi86GLNBJVpSlz0RL2YGcgWjhviaT5j0QATa3bFGgQZXMP4jjL6c3" +
                "G/DXhu12kfjb8YTli0OKMWOKHyvDbeLUuZcaCtYIdrVYrtzVmq2TZbGM1w9SoWk49tyEGBXYyRxVjDU3cTBhU/ZSOpC30pa11+iMOmI81vG0VIobdt/tXHugv0i7WkVuUv" +
                "ackvy0oxclCMZ2vG16V7uA==",
        ]),
        (24_000, 1, [
            "AThXqOjqGhCchLCz3niuK4qdZdebrnXeb9ubkpBFLKsr/2HQvA7dtLJTRUsFeOx1eDh/s/34Gob1QoKHtvBBAYbSAJxLvuuQnjiDgZZMhXr7yNXEhKTUoJwMbrjkRuWyhQ" +
                "BgbqYpR01xA5yqiPMVSAi7uHVFcQT1F3MF9WHc9Qbp6j81x6orgJrqva4d0kiAlgARecSAaYJPpRHdv7OnuQnfJ5QGXgruk+q8Cxv8AfavqwKTwV1bT/bG/qquIQWAB7ZZ" +
                "QdtMAPXRkUjB94O85WfMGN3xMbvQR7hX1AxGsPfUB8iIon4wg+RutllV1I063epAAW8ATAfW0lY8F/DyY4iEMzEwAvjehiA12KMmkH2zByScbAFb//h9XEBBkW6D4AfIve" +
                "daDoEGBk+g4o4=",
            "AUKe2spCwyi1Lqy0RFzZal05/Xf2+vO1TJM9ddP0/UAfPXD9P1AHrXD3+JXG6AN/rZecGyLVsva3M+Fs9pN1dZKayMYQS9svttNfD6mlLQ4ocII2q0We8M01iAjPAGy1jD" +
                "EaZWHa+kwstqtvivnAaZK1zQePpIsDtAUeQc0SOi1JytehPFsOd5KfP2I/rm8xNSf6HoGNpZd/hJVh2n+EpcAFGc7RuDXvHBP0CV7Jt7eJB6IVlXa61IJddOdNR3EWVTBa" +
                "e1lwPyC5/QwHwbpJa1zSjik0iWDb096Jb+iXwbuK9KPhLHLwuKoYVbOEx32qk2d/pgrTaal+2J9l+heY3AM4",
            "AR73rMUBy/+mcpvz7ZqXXHO9XV/P/T/z4Vx3xzKulIqVSoNd/QgaKKKKhkmnETZoEy3q5siWsZDxgxzzME1V4T7yMi9KUYcsbJsvalb0stFO5mSnctatCVtMK2Ss302mtX" +
                "TljbAh/3xc2/DcoE2VnvfJJTxyldWHKfdGLDeRLSHfZCLkkQJqdSP6bZKEMk4ogqFilMlBMXJJUiFQXlcBIdaAIp+zgA==",
            "AJI3rFNRaSECQn//P/8Pj/X5+/05vWXfjV98Zzz9YzS6FSCkigIf7///f/k/9///v/+sCBC1U3HdPYYhJMKiikAuLRJMQtGGBedqq1wCsP4jjDTm4uGuN2tI5OUJyxaH1R" +
                "jrxxQ03bbxal0fpjQV05pQ7WqxEGqZsmy60lmUh6LWT46Lg0mbJ4ygiZxaqoDVb6DQxNy+AEOYV9IOaJRL7Tu3qUrcDRQPgZ8/0EfYgQAsNSvG3N9oYuyCMV0aSFViNSLm" +
                "YwBts9u016zaasdGoTG8m2lRrarR7zvXoTd0P1p6e2np8Vq4",
        ]),
        (16_000, 1, [
            "ATpTqKiKKjWQz9vjrfmqkVN89XUjLlIuolIDbuJ6F1Xgtt9S+Rgqp2Or5ve4O7gX5iqBkX7rQwNpdtxFkGC4BJxKlCBCMmpQ0pNCQVVov/zGvxISk1KCcDGXIrkUbQ2ljY" +
                "NtCAG1t/lBt7HIukR2WUERtGIoS1zYMbMo3DtBgDEcZZEB3ahg/xAH5ycm+uau50DdJB9+lYsHaw0B9/U84E6sonDKIMFgyRVIxiLJQsFHyQBTO6eAuZ6JbjUbpyyosGcI" +
                "C6EW5LkJHZUUmGAuplNTzEFhpTlAUVRB+9hslQovlujK+VSv6Zy3X1ZWWzdFUjluaVbeqcLqXTfN0g7HyigcrHayV7k4",
            "AUKc2sp0MsxU5sxE6sxU5c/rv7fjjFUrXv56fp+oB9vPD9P1APt7aevYADf62XnBsk2Y6oaS3f42c5N1Txyms5eXNO2axS2C1FMXnBCdQxBekkJDuOquof0wABejjUvoVI" +
                "ER6hgqq7reEHFC4TxtxHRtQDEz1gfjVZFy/ngV3/hbVmhJvmKgyJI7NOBSOPpJwvpTdkutu2pFOJ3ba90Uu4QVHaLwq/B+kFbnnxBQlmlustO9Uv9RSXK9on92+w3uZ8Z2" +
                "s8mm3Kk6U4nDQSvAES+PbQnq2od3YrhPyOsdLE1hlT4UE+YrCsryDCvuemLSnKxfCVX2D6wxy8LpgEg6L2/FGgqJs4xwsFg8cj6Za5FOBRZVDXpc",
            "ASTzrISmDIUIUEG+f48lkqtHz7al1lderm4lXUAUfunmnKoM+6R+45NA7fVfsDmppqTHoPSW+rmyJaAPHaY55nhlqvKt8MO7H/G9fIaZv2CrLgQl0ZwNjffurOiw7Q8DO6" +
                "4WhcEsjA7WouooErqJACVic+ADxI3u16Pkgv7omVO2oDZnvNu5/X3mk49WfnOfzTp5g5q8m86DbxmagvGNVqVi/0SSenPnTzcyt8sIqNV2k0ADbcdaEaLP1Emd1ASzHcA=",
            "ARgzrCAbCJ0LIUu//tceyus51cyfb7513dNYvKuIVdBxDjd+bEBJQoXiCvXxqW8E5SRTSQ4AAVrdu4arDK/eYf6TphXYFZ1Lu2H4Lta/k6fBOq5GibchhNPdFrdQ/NUGdJ" +
                "eh7ASZtCZtVZPXYtUmqI6Y4ZbI6NgfWSbgkhOXwHTWY/nuh/jBDgpgwCFguswT6V/E6AA7HoQX8WBRxw2eTaS89vpUTRjXGdzcjt1N/TBXFvX8nz3nhf6D3nC8BzcP9397" +
                "bPsP8fWyxn5XhQnP7ePxn289tP4TSm7f1o/w",
        ]),
        (8_000, 1, [
            "AUJSrKhaGlGDA3z+v46/bJe+c6iTeirKrWRK4tA6na6oLGUwolWFVZ53V/n/V+Z+vwlxe2+Dbd3VtG5vMeZuKc9apwr5ufzEWQYLgAeOb6lCQkJwE4GWOltF/+Y1+pWyk1" +
                "KC/dfc/settDaWNg20IAbW3+UG3sdQYRvQoIjaMRQlrm5TZlG4cZAAOOMsiA7tQwf4gD85OTBmrrwMxZXlYsegQ+/kOkocr0//jT5Ad1IxkP+8QSxvjzmn34SkLMH/w6RH" +
                "HGf5Xy+nTOJLyPv9MQQKIiDlBUszU38tI7ZYKL5bonyJjC5GJUTE5V6rkb87EAwtKZTSYYw47aqaRJ7udiJqYZnplvVdBEqhUBplgWJg1xWcPbx8iZQvcOPCVUE+XXREuA" +
                "==",
            "AUKc2spCoyyzgp1ZZwUxO0zTpz+u/t9+sqpVa9+On6fqAe/HD9P1APfzb5+jWwDf62XnBslCtl7W5nxafOTdU8cprOXlzTtmsUtg7WlL1O6HDDVXK0bfG5h+6NJ0NtaKk8" +
                "FFQDJlerBNBy89ecRKYGPWkrSp+eVe/rEnQk3ziwyJS2Hp6MbE91mWyXi1llIXbbXuil3CCo7Rdp/hMXABoZztG4Nd2Zl/UKSvZN+7czjZMTwVSnhrRuaOFA22vZj49Cdx" +
                "PbVcKOS2+r0N1L+N2BLaKbaXHpSaTvwYNv1Y5eFfxEUKtnDbKk+cY4WTg8cjO3cinMxZVDU3",
            "AUzyrKRqCVUIz9/9/j/+1Vac99Xcvu6KuirKXUADRRUKVKwxjJocgAd13A7qwqHHkZEpc6xyKRkWAlI8qNJwL5OrEI0as/TiUK+StVUtJB4zGPPM8MtQz+4IIPxsOe00LA" +
                "c59btfmdsbq8EKOseBgxQK4JbjAW0isBK6itWSVic+ADxI3umXxBf3RMJ21A+xoGg5/X3KTj1Z+c5/NOnmDmrybsQaMNqSAmpCVizokk9OfOnm5lb5PFRqutNAA23HWhGi" +
                "z9RJndQEsxw2VvHoOM1hKsMucA==",
            "AVgygDYQDYiNISy//TX/Hes1v3++KuuMVdY1WWqUkAACShQvEuA9/+x8zYE2ofVotKo+8OSme+IMiV1bB2R5NDQQYfxHGKqupVe82oPLSB5L8iYl+Mv8ugz3eYF2KLBRhE" +
                "f1EfbyBC1BAq1oD4BCK7sFDDu60lmAeLWEDouDSZsnjKCJnFqqgNGfQYom5fACHMyvpBzRKJfad29SlbgaKB8DPn+gj7ECAFhqV425vtDF2QRiujSX",
        ]),
    ]
}
